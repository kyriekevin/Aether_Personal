import Foundation

struct DigestInput: Sendable {
    let sourceInstance: String
    let spaceId: String
    let categoryKey: String
    let entityId: String
    let field: String
    let oldValue: FieldValue
    let newValue: JSONValue
    let baseEntity: JSONValue
    let baseEntityFingerprint: String
    let schemaFingerprint: String
}

enum WritePolicy {
    static let managedFieldPrefixes: [String] = [
        "booking_", "ledger_", "split_ledger", "trip_split_", "trip_repayment", "trip_cost_"
    ]
    static let managedFieldKeys: Set<String> = [
        "booking_calendar", "booking_link", "booking_canceled_for", "booking_event_uid",
        "calendar_link", "calendar_event_link", "trip_split_group", "trip_repayments",
        "trip_cost_share", "trip_split_ledger"
    ]

    static func resolveWritableField(rawType: JSONValue, field: String) throws -> FieldInfo {
        let typeObj = rawType.objectValue ?? [:]
        let props = typeObj["props"]?.arrayValue ?? []
        guard let prop = props.compactMap(\.objectValue).first(where: { $0["key"]?.stringValue == field }) else {
            throw BridgeError(
                code: .fieldNotWritable,
                message: "字段「\(field)」不存在于该分类结构，拒绝写入",
                detail: "unknown_field"
            )
        }
        if field.hasPrefix("_") || managedFieldKeys.contains(field)
            || managedFieldPrefixes.contains(where: { field.hasPrefix($0) }) {
            throw BridgeError(
                code: .fieldNotWritable,
                message: "字段「\(field)」是受管字段，写回只允许普通非托管字段",
                detail: "managed_field"
            )
        }
        let kind = FieldKind(raw: prop["kind"]?.stringValue ?? "")
        if kind == .rollup {
            throw BridgeError(
                code: .fieldNotWritable,
                message: "字段「\(field)」是自动汇总（受管计算字段），不能写回",
                detail: "managed_field:rollup"
            )
        }
        let writableNames = typeObj["values_schema"]?.objectValue?["properties"]?.objectValue ?? [:]
        guard writableNames[field] != nil else {
            throw BridgeError(
                code: .fieldNotWritable,
                message: "字段「\(field)」不在可写字段 schema 中（视为受管字段），拒绝写入",
                detail: "not_in_values_schema"
            )
        }
        guard kind.isOrdinaryScalar else {
            let kindName = kind.rawValue.isEmpty ? "未知" : kind.rawValue
            throw BridgeError(
                code: .fieldNotWritable,
                message: "字段「\(field)」的类型「\(kindName)」不是普通单值字段，拒绝写入",
                detail: "unsupported_field_kind"
            )
        }
        let options = (prop["options"]?.arrayValue ?? []).compactMap(\.stringValue)
        let maxLength = extractMaxLength(from: writableNames[field])
        return FieldInfo(key: field, kind: kind, options: options, maxLength: maxLength)
    }

    private static func extractMaxLength(from schema: JSONValue?) -> Int? {
        guard let schema else { return nil }
        if let obj = schema.objectValue {
            if let maxLen = obj["maxLength"]?.intValue {
                return maxLen
            }
            if let anyOf = obj["anyOf"]?.arrayValue {
                for item in anyOf {
                    if let maxLen = extractMaxLength(from: item) {
                        return maxLen
                    }
                }
            }
        }
        return nil
    }

    static func parseNewValue(input: NewValueInput, fieldInfo: FieldInfo) throws -> JSONValue {
        switch input {
        case .json(let raw):
            guard let data = raw.data(using: .utf8),
                  let any = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
                throw BridgeError(
                    code: .fieldNotWritable,
                    message: "--value-json 不是有效 JSON",
                    detail: "value_does_not_match_schema"
                )
            }
            return JSONValue.from(any: any)
        case .text(let raw):
            switch fieldInfo.kind {
            case .number:
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if let intVal = Int64(trimmed) {
                    return .int(intVal)
                }
                if let doubleVal = Double(trimmed), doubleVal.isFinite {
                    return .double(doubleVal)
                }
                throw BridgeError(
                    code: .fieldNotWritable,
                    message: "--value 必须是数字",
                    detail: "value_does_not_match_schema"
                )
            case .boolean:
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if trimmed == "true" { return .bool(true) }
                if trimmed == "false" { return .bool(false) }
                throw BridgeError(
                    code: .fieldNotWritable,
                    message: "--value 必须是 true 或 false",
                    detail: "value_does_not_match_schema"
                )
            default:
                return .string(raw)
            }
        }
    }

    static func validateValue(_ value: JSONValue, fieldInfo: FieldInfo) throws {
        if value == .null {
            return
        }
        switch fieldInfo.kind {
        case .text, .url:
            guard case .string(let s) = value else {
                throw invalidValue("字段「\(fieldInfo.key)」需要文本值")
            }
            if fieldInfo.kind == .url && s.isEmpty {
                throw invalidValue("链接字段不能为空（清空请用 null）")
            }
            if let maxLength = fieldInfo.maxLength, s.count > maxLength {
                throw invalidValue("文本长度超过 schema 允许的 \(maxLength) 个字符")
            }
        case .enumeration:
            guard case .string(let s) = value else {
                throw invalidValue("选项字段需要文本值")
            }
            if !fieldInfo.options.isEmpty && !fieldInfo.options.contains(s) {
                throw invalidValue("选项值不在 schema 允许的选项中")
            }
        case .date:
            guard case .string(let s) = value, isValidDateString(s) else {
                throw invalidValue("日期字段需要 YYYY-MM-DD")
            }
        case .number:
            switch value {
            case .int, .double:
                break
            default:
                throw invalidValue("数字字段需要数字值")
            }
        case .boolean:
            guard case .bool = value else {
                throw invalidValue("布尔字段需要 true/false")
            }
        case .rollup, .relation, .other:
            throw invalidValue("字段类型不在可写范围内")
        }
    }

    private static func isValidDateString(_ value: String) -> Bool {
        let parts = value.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              (1...12).contains(month), (1...31).contains(day) else {
            return false
        }
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let date = calendar.date(from: comps) else { return false }
        let back = calendar.dateComponents([.year, .month, .day], from: date)
        return back.year == year && back.month == month && back.day == day
    }

    private static func invalidValue(_ message: String) -> BridgeError {
        BridgeError(
            code: .fieldNotWritable,
            message: message,
            detail: "value_does_not_match_schema"
        )
    }

    static func schemaFingerprint(
        spaceId: String,
        spaceName: String,
        categoryKey: String,
        categoryName: String,
        rawType: JSONValue
    ) -> String {
        var obj: [String: JSONValue] = [
            "space_id": .string(spaceId),
            "space_name": .string(spaceName),
            "category_key": .string(categoryKey),
            "category_name": .string(categoryName)
        ]
        if let typeObj = rawType.objectValue {
            for key in ["key", "name", "flow", "props", "values_schema"] {
                if let value = typeObj[key] {
                    obj[key] = value
                }
            }
        }
        return sha256Hex(JSONValue.object(obj).canonicalJSONString())
    }

    static func previewDigest(_ input: DigestInput) -> String {
        let payload: JSONValue = .object([
            "version": .string("pa27.diff.v1"),
            "source_instance": .string(input.sourceInstance),
            "space_id": .string(input.spaceId),
            "category_key": .string(input.categoryKey),
            "entity_id": .string(input.entityId),
            "field": .string(input.field),
            "old_value": input.oldValue.value,
            "old_value_present": .bool(input.oldValue.present),
            "new_value": input.newValue,
            "base_entity": input.baseEntity,
            "base_entity_fingerprint": .string(input.baseEntityFingerprint),
            "schema_fingerprint": .string(input.schemaFingerprint)
        ])
        return sha256Hex(payload.canonicalJSONString())
    }

    static func proposalDigestMatchesSelf(_ proposal: WriteDiffProposal) -> Bool {
        let recomputed = previewDigest(DigestInput(
            sourceInstance: proposal.sourceInstance,
            spaceId: proposal.spaceId,
            categoryKey: proposal.categoryKey,
            entityId: proposal.entityId,
            field: proposal.field,
            oldValue: proposal.oldValue,
            newValue: proposal.newValue,
            baseEntity: proposal.baseEntity,
            baseEntityFingerprint: proposal.baseEntityFingerprint,
            schemaFingerprint: proposal.schemaFingerprint
        ))
        return recomputed == proposal.previewDigest
    }
}

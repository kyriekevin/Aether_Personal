import Foundation

public enum NewValueInput: Sendable {
    case raw(String)
    case json(String)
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
    public let oldValue: JSONValue
    public let oldValuePresent: Bool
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
            "old_value": oldValue.toAny(),
            "old_value_present": oldValuePresent,
            "new_value": newValue.toAny(),
            "diff": [
                "field": field,
                "before": oldValue.toAny(),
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
            oldValue: oldValue,
            oldValuePresent: oldValuePresent,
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
    public let status: String
    public let verified: Bool
    public let previewDigest: String
    public let spaceId: String
    public let spaceName: String
    public let categoryKey: String
    public let categoryName: String
    public let entityId: String
    public let field: String
    public let oldValue: JSONValue
    public let oldValuePresent: Bool
    public let newValue: JSONValue
    public let writeAttempted: Bool
    public let writeCallsSent: Int
    public let writeTransport: String
    public let writeToolArguments: JSONValue?
    public let writeError: String?
    public let readback: WriteReadbackSummary?
    public let readbackError: String?
    public let observedAt: String
    public let message: String?

    public func toJSONObject() -> [String: Any] {
        var out: [String: Any] = [
            "mode": "single_field_write_receipt",
            "status": status,
            "verified": verified,
            "preview_digest": previewDigest,
            "space_id": spaceId,
            "space_name": spaceName,
            "category_key": categoryKey,
            "category_name": categoryName,
            "entity_id": entityId,
            "field": field,
            "old_value": oldValue.toAny(),
            "old_value_present": oldValuePresent,
            "new_value": newValue.toAny(),
            "write_attempted": writeAttempted,
            "write_calls_sent": writeCallsSent,
            "retried": false,
            "write_transport": writeTransport,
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
        if status == "unknown" {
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

public struct WritebackService {
    static let ordinaryScalarKinds: Set<String> = ["text", "number", "boolean", "date", "enum", "url"]
    static let managedFieldPrefixes: [String] = [
        "booking_", "ledger_", "split_ledger", "trip_split_", "trip_repayment", "trip_cost_"
    ]
    static let managedFieldKeys: Set<String> = [
        "booking_calendar", "booking_link", "booking_canceled_for", "booking_event_uid",
        "calendar_link", "calendar_event_link", "trip_split_group", "trip_repayments",
        "trip_cost_share", "trip_split_ledger"
    ]

    struct FieldInfo {
        let key: String
        let kind: String
        let options: [String]
        let maxLength: Int?
    }

    // MARK: - Preview (read-only)

    public static func preview(
        client: SpacesMCPClient,
        allowedPairs: [SpaceCategoryPair],
        spaceId: String,
        categoryKey: String,
        entityId: String,
        field: String,
        newValueInput: NewValueInput,
        observedAt: String,
        compensationOf: String? = nil
    ) throws -> WriteDiffProposal {
        guard !field.isEmpty else {
            throw BridgeError(code: .invalidArguments, message: "必须提供 --field <key>")
        }
        let context = try ReaderService.resolveAuthorizedCategory(
            client: client,
            spaceId: spaceId,
            categoryKey: categoryKey,
            allowedPairs: allowedPairs,
            allowedFields: nil
        )
        let fieldInfo = try resolveWritableField(rawType: context.rawType, field: field)
        let newValue = try parseNewValue(input: newValueInput, fieldInfo: fieldInfo)
        try validateValue(newValue, fieldInfo: fieldInfo)

        let verified = try ReaderService.fetchVerifiedEntityById(
            client: client,
            spaceId: spaceId,
            categoryKey: categoryKey,
            entityId: entityId
        )
        let raw = verified.raw
        let oldValue: JSONValue
        let oldPresent: Bool
        if let found = raw.values[field], found != .null {
            oldValue = found
            oldPresent = true
        } else {
            oldValue = .null
            oldPresent = false
        }
        if oldValue == newValue {
            throw BridgeError(code: .invalidArguments, message: "新旧值相同，没有可预览的单字段差异", detail: "no_change")
        }

        let sourceInstance = ReaderService.sourceInstanceLabel(client: client)
        let schemaFP = schemaFingerprint(
            spaceId: context.spaceDetail.id,
            spaceName: context.spaceDetail.name,
            categoryKey: context.categoryInfo.categoryKey,
            categoryName: context.categoryInfo.categoryName,
            rawType: context.rawType
        )
        let baseEntity = raw.canonicalJSONValue()
        let baseFP = raw.contentFingerprint()
        let digest = previewDigest(
            sourceInstance: sourceInstance,
            spaceId: context.spaceDetail.id,
            categoryKey: context.categoryInfo.categoryKey,
            entityId: raw.id,
            field: field,
            oldValue: oldValue,
            oldValuePresent: oldPresent,
            newValue: newValue,
            baseEntity: baseEntity,
            baseEntityFingerprint: baseFP,
            schemaFingerprint: schemaFP
        )
        return WriteDiffProposal(
            sourceInstance: sourceInstance,
            spaceId: context.spaceDetail.id,
            spaceName: context.spaceDetail.name,
            categoryKey: context.categoryInfo.categoryKey,
            categoryName: context.categoryInfo.categoryName,
            entityId: raw.id,
            entityTitle: raw.title,
            field: field,
            fieldKind: fieldInfo.kind,
            oldValue: oldValue,
            oldValuePresent: oldPresent,
            newValue: newValue,
            baseEntity: baseEntity,
            baseEntityFingerprint: baseFP,
            schemaFingerprint: schemaFP,
            observedAt: observedAt,
            capability: client.writeCapability,
            previewDigest: digest,
            compensationOf: compensationOf
        )
    }

    // MARK: - Confirm (explicit authorization, bound to preview digest, read back first)

    public static func confirm(
        client: SpacesMCPClient,
        proposalPath: String,
        allowedPairs: [SpaceCategoryPair],
        confirmExplicit: Bool,
        exclusiveTestCopy: Bool,
        timeoutMs: Int,
        observedAt: String,
        makeReadOnlyClient: () throws -> SpacesMCPClient
    ) throws -> WriteConfirmOutcome {
        guard confirmExplicit else {
            throw BridgeError(
                code: .confirmationRequired,
                message: "写回需要显式确认（--confirm）",
                detail: "confirmation_required"
            )
        }
        let proposal = try WriteDiffProposal.load(path: proposalPath)
        guard proposalDigestMatchesSelf(proposal) else {
            throw BridgeError(
                code: .previewConflict,
                message: "预览提案摘要与内容不一致（疑似被修改），拒绝确认",
                detail: "proposal_tampered"
            )
        }
        let capability = client.writeCapability
        guard capability.toolAvailable else {
            throw BridgeError(
                code: .schemaUnavailable,
                message: "Spaces MCP 缺少受控写工具 entity_write，拒绝写回"
            )
        }
        guard exclusiveTestCopy else {
            throw BridgeError(
                code: .exclusiveCopyRequired,
                message: "entity_write 为无条件写（无版本条件或幂等键）；共享目标必须停留在预览，未发送任何写入。仅一次性独占测试副本可演示，需显式 --exclusive-test-copy",
                detail: "unconditional_write_shared_target_preview_only"
            )
        }
        guard allowedPairs.contains(SpaceCategoryPair(spaceId: proposal.spaceId, categoryKey: proposal.categoryKey)) else {
            throw BridgeError(
                code: .accessDenied,
                message: "拒绝写入未授权分类 \(proposal.spaceId):\(proposal.categoryKey)（请通过 --allow 显式授权）"
            )
        }

        let context = try ReaderService.resolveAuthorizedCategory(
            client: client,
            spaceId: proposal.spaceId,
            categoryKey: proposal.categoryKey,
            allowedPairs: allowedPairs,
            allowedFields: nil
        )
        let fieldInfo = try resolveWritableField(rawType: context.rawType, field: proposal.field)
        try validateValue(proposal.newValue, fieldInfo: fieldInfo)
        let schemaFP = schemaFingerprint(
            spaceId: context.spaceDetail.id,
            spaceName: context.spaceDetail.name,
            categoryKey: context.categoryInfo.categoryKey,
            categoryName: context.categoryInfo.categoryName,
            rawType: context.rawType
        )
        let verified = try ReaderService.fetchVerifiedEntityById(
            client: client,
            spaceId: proposal.spaceId,
            categoryKey: proposal.categoryKey,
            entityId: proposal.entityId
        )
        let currentRaw = verified.raw
        let sourceInstance = ReaderService.sourceInstanceLabel(client: client)
        let currentOld: JSONValue
        let currentOldPresent: Bool
        if let found = currentRaw.values[proposal.field], found != .null {
            currentOld = found
            currentOldPresent = true
        } else {
            currentOld = .null
            currentOldPresent = false
        }
        let currentDigest = previewDigest(
            sourceInstance: sourceInstance,
            spaceId: proposal.spaceId,
            categoryKey: proposal.categoryKey,
            entityId: currentRaw.id,
            field: proposal.field,
            oldValue: currentOld,
            oldValuePresent: currentOldPresent,
            newValue: proposal.newValue,
            baseEntity: currentRaw.canonicalJSONValue(),
            baseEntityFingerprint: currentRaw.contentFingerprint(),
            schemaFingerprint: schemaFP
        )

        guard let baseRaw = ReaderService.parseRawEntity(proposal.baseEntity) else {
            throw BridgeError(
                code: .previewConflict,
                message: "预览提案缺少可校验的基线条目快照",
                detail: "proposal_tampered"
            )
        }
        let expectedPost = applyChange(to: baseRaw, field: proposal.field, newValue: proposal.newValue)

        if currentDigest != proposal.previewDigest {
            // Not the previewed pre-state. Could be an idempotent replay of the same request.
            if sourceInstance == proposal.sourceInstance,
               schemaFP == proposal.schemaFingerprint,
               entityMatchesExpected(actual: currentRaw, expected: expectedPost) {
                let summary = makeReadbackSummary(base: baseRaw, actual: currentRaw, field: proposal.field, expectedNewValue: proposal.newValue)
                let result = WriteConfirmResult(
                    status: "already_applied",
                    verified: true,
                    previewDigest: proposal.previewDigest,
                    spaceId: proposal.spaceId,
                    spaceName: proposal.spaceName,
                    categoryKey: proposal.categoryKey,
                    categoryName: proposal.categoryName,
                    entityId: proposal.entityId,
                    field: proposal.field,
                    oldValue: proposal.oldValue,
                    oldValuePresent: proposal.oldValuePresent,
                    newValue: proposal.newValue,
                    writeAttempted: false,
                    writeCallsSent: 0,
                    writeTransport: "none",
                    writeToolArguments: nil,
                    writeError: nil,
                    readback: summary,
                    readbackError: nil,
                    observedAt: observedAt,
                    message: "同一确认请求已执行过（回读与写后状态一致），未重发写入"
                )
                return WriteConfirmOutcome(result: result, exitCode: 0)
            }
            throw BridgeError(
                code: .previewConflict,
                message: "确认与预览差异版本不匹配：确认前来源已变化或目标/旧值/schema 已改变，拒绝写入且未重发",
                detail: "source_changed_before_confirm"
            )
        }

        // Pre-write validation passed. Send exactly one narrowed entity_write call.
        let writeArguments: [String: JSONValue] = [
            "space": .string(proposal.spaceId),
            "id": .string(proposal.entityId),
            "values": .object([proposal.field: proposal.newValue])
        ]
        let writeArgsJSON = JSONValue.object(writeArguments)

        var transport = "response"
        var writeError: String?
        var writeServerError: BridgeError?
        do {
            let outcome = try client.callEntityWriteTool(arguments: writeArguments, timeoutMs: timeoutMs)
            switch outcome {
            case .response:
                transport = "response"
            case .serverError(let err):
                transport = "server_error"
                writeServerError = err
                writeError = "\(err.code.rawValue): \(err.message)"
            case .timedOut:
                transport = "timed_out"
            case .connectionClosed(let detail):
                transport = "connection_closed"
                writeError = detail
            }
        } catch let err as BridgeError {
            transport = "send_error"
            writeError = "\(err.code.rawValue): \(err.message)"
        } catch {
            transport = "send_error"
            writeError = SpacesMCPClient.redactPaths(error.localizedDescription)
        }
        let writeCallsSent = client.auditLog.filter { $0.toolName == "entity_write" }.count

        // Independent readback on a fresh read-only connection (timeout/stream break reads back first)
        var readbackRaw: ReaderService.RawEntity?
        var readbackError: String?
        do {
            let rb = try makeReadOnlyClient()
            defer {
                rb.close()
                client.absorbAudit(rb.auditLog)
            }
            try rb.handshake()
            let verifiedBack = try ReaderService.fetchVerifiedEntityById(
                client: rb,
                spaceId: proposal.spaceId,
                categoryKey: proposal.categoryKey,
                entityId: proposal.entityId
            )
            readbackRaw = verifiedBack.raw
        } catch let err as BridgeError {
            readbackError = "\(err.code.rawValue): \(err.message)"
        } catch {
            readbackError = SpacesMCPClient.redactPaths(error.localizedDescription)
        }

        if let readbackRaw {
            let summary = makeReadbackSummary(base: baseRaw, actual: readbackRaw, field: proposal.field, expectedNewValue: proposal.newValue)
            if summary.matchesExpected {
                let result = WriteConfirmResult(
                    status: "verified",
                    verified: true,
                    previewDigest: proposal.previewDigest,
                    spaceId: proposal.spaceId,
                    spaceName: proposal.spaceName,
                    categoryKey: proposal.categoryKey,
                    categoryName: proposal.categoryName,
                    entityId: proposal.entityId,
                    field: proposal.field,
                    oldValue: proposal.oldValue,
                    oldValuePresent: proposal.oldValuePresent,
                    newValue: proposal.newValue,
                    writeAttempted: true,
                    writeCallsSent: writeCallsSent,
                    writeTransport: transport,
                    writeToolArguments: writeArgsJSON,
                    writeError: writeError,
                    readback: summary,
                    readbackError: nil,
                    observedAt: observedAt,
                    message: transport == "response" ? "写入后已通过独立回读核实" : "写入响应不确定/丢失，已先回读并核实，未盲重试"
                )
                return WriteConfirmOutcome(result: result, exitCode: 0)
            }
        }

        if transport == "server_error" {
            // Explicit server rejection: state was not changed as expected; surface refusal without retry.
            if let writeServerError {
                throw writeServerError
            }
            throw BridgeError(
                code: .backendError,
                message: "Spaces MCP 拒绝了单字段写入（已回读，未重试）",
                detail: writeError
            )
        }

        let readbackSummary = readbackRaw.map { makeReadbackSummary(base: baseRaw, actual: $0, field: proposal.field, expectedNewValue: proposal.newValue) }
        let result = WriteConfirmResult(
            status: "unknown",
            verified: false,
            previewDigest: proposal.previewDigest,
            spaceId: proposal.spaceId,
            spaceName: proposal.spaceName,
            categoryKey: proposal.categoryKey,
            categoryName: proposal.categoryName,
            entityId: proposal.entityId,
            field: proposal.field,
            oldValue: proposal.oldValue,
            oldValuePresent: proposal.oldValuePresent,
            newValue: proposal.newValue,
            writeAttempted: transport != "send_error",
            writeCallsSent: writeCallsSent,
            writeTransport: transport,
            writeToolArguments: writeArgsJSON,
            writeError: writeError,
            readback: readbackSummary,
            readbackError: readbackError,
            observedAt: observedAt,
            message: "写入结果未知：已先独立回读但状态与预期不一致，已停止且零盲重试"
        )
        return WriteConfirmOutcome(result: result, exitCode: BridgeErrorCode.writeOutcomeUnknown.exitCode)
    }

    static func applyChange(to base: ReaderService.RawEntity, field: String, newValue: JSONValue) -> ReaderService.RawEntity {
        var values = base.values
        if newValue == .null {
            values.removeValue(forKey: field)
        } else {
            values[field] = newValue
        }
        return ReaderService.RawEntity(
            id: base.id,
            type: base.type,
            title: base.title,
            status: base.status,
            phase: base.phase,
            values: values,
            created: base.created,
            updated: base.updated
        )
    }

    static func entityMatchesExpected(actual: ReaderService.RawEntity, expected: ReaderService.RawEntity) -> Bool {
        actual.id == expected.id
            && actual.type == expected.type
            && actual.title == expected.title
            && actual.status == expected.status
            && actual.phase == expected.phase
            && actual.created == expected.created
            && actual.values == expected.values
    }

    static func makeReadbackSummary(base: ReaderService.RawEntity, actual: ReaderService.RawEntity, field: String, expectedNewValue: JSONValue) -> WriteReadbackSummary {
        let keySet = Set(base.values.keys).union(actual.values.keys)
        let changed = keySet.filter { key in
            let before = base.values[key] ?? .null
            let after = actual.values[key] ?? .null
            return before != after
        }.sorted()
        let expected = applyChange(to: base, field: field, newValue: expectedNewValue)
        var entityObj = actual.canonicalJSONValue().objectValue ?? [:]
        entityObj["fingerprint"] = .string(actual.contentFingerprint())
        return WriteReadbackSummary(
            entity: .object(entityObj),
            matchesExpected: entityMatchesExpected(actual: actual, expected: expected),
            changedFields: changed,
            onlyTargetFieldChanged: changed == [field]
        )
    }

    // MARK: - Compensating write preview (undo is a separate confirmed write, never delete)

    private struct PriorReceipt {
        let spaceId: String
        let categoryKey: String
        let entityId: String
        let field: String
        let oldValue: JSONValue
        let oldValuePresent: Bool
        let newValue: JSONValue
        let previewDigest: String
    }

    private static func loadPriorReceipt(path: String) throws -> PriorReceipt {
        let data: Data
        do {
            data = try Data(contentsOf: URL(fileURLWithPath: path))
        } catch {
            throw BridgeError(
                code: .invalidArguments,
                message: "无法读取写回回执文件",
                detail: SpacesMCPClient.redactPaths(error.localizedDescription)
            )
        }
        guard let any = try? JSONSerialization.jsonObject(with: data),
              let obj = any as? [String: Any] else {
            throw BridgeError(code: .invalidArguments, message: "写回回执文件不是有效 JSON", detail: "invalid_receipt")
        }
        let root = JSONValue.from(any: obj).objectValue ?? [:]
        guard root["mode"]?.stringValue == "single_field_write_receipt",
              let status = root["status"]?.stringValue,
              status == "verified" || status == "already_applied",
              root["verified"]?.boolValue == true,
              let spaceId = root["space_id"]?.stringValue,
              let categoryKey = root["category_key"]?.stringValue,
              let entityId = root["entity_id"]?.stringValue,
              let field = root["field"]?.stringValue,
              let oldValue = root["old_value"],
              let oldValuePresent = root["old_value_present"]?.boolValue,
              let newValue = root["new_value"],
              let previewDigest = root["preview_digest"]?.stringValue else {
            throw BridgeError(
                code: .invalidArguments,
                message: "写回回执无效或未核实，无法据此生成补偿预览",
                detail: "invalid_receipt"
            )
        }
        return PriorReceipt(
            spaceId: spaceId,
            categoryKey: categoryKey,
            entityId: entityId,
            field: field,
            oldValue: oldValue,
            oldValuePresent: oldValuePresent,
            newValue: newValue,
            previewDigest: previewDigest
        )
    }

    public static func compensatePreview(
        client: SpacesMCPClient,
        receiptPath: String,
        allowedPairs: [SpaceCategoryPair],
        observedAt: String
    ) throws -> WriteDiffProposal {
        let receipt = try loadPriorReceipt(path: receiptPath)
        guard allowedPairs.contains(SpaceCategoryPair(spaceId: receipt.spaceId, categoryKey: receipt.categoryKey)) else {
            throw BridgeError(
                code: .accessDenied,
                message: "拒绝补偿未授权分类 \(receipt.spaceId):\(receipt.categoryKey)（请通过 --allow 显式授权）"
            )
        }
        let context = try ReaderService.resolveAuthorizedCategory(
            client: client,
            spaceId: receipt.spaceId,
            categoryKey: receipt.categoryKey,
            allowedPairs: allowedPairs,
            allowedFields: nil
        )
        let fieldInfo = try resolveWritableField(rawType: context.rawType, field: receipt.field)
        let restoreValue: JSONValue = receipt.oldValuePresent ? receipt.oldValue : .null
        try validateValue(restoreValue, fieldInfo: fieldInfo)

        let verified: (raw: ReaderService.RawEntity, rounds: Int)
        do {
            verified = try ReaderService.fetchVerifiedEntityById(
                client: client,
                spaceId: receipt.spaceId,
                categoryKey: receipt.categoryKey,
                entityId: receipt.entityId
            )
        } catch let err as BridgeError where err.code == .notFound {
            throw BridgeError(
                code: .compensationConflict,
                message: "补偿冲突：回执目标条目已不存在，禁止覆盖写入",
                detail: "compensation_target_missing"
            )
        }
        let raw = verified.raw
        let currentValue: JSONValue
        if let found = raw.values[receipt.field], found != .null {
            currentValue = found
        } else {
            currentValue = .null
        }
        guard currentValue == receipt.newValue else {
            throw BridgeError(
                code: .compensationConflict,
                message: "补偿冲突：目标字段当前值已不是先前写入的值，禁止覆盖他人修改",
                detail: "compensation_target_changed"
            )
        }
        let currentPresent = currentValue != .null
        if currentValue == restoreValue {
            throw BridgeError(code: .invalidArguments, message: "补偿前后值相同，没有可预览的差异", detail: "no_change")
        }

        let schemaFP = schemaFingerprint(
            spaceId: context.spaceDetail.id,
            spaceName: context.spaceDetail.name,
            categoryKey: context.categoryInfo.categoryKey,
            categoryName: context.categoryInfo.categoryName,
            rawType: context.rawType
        )
        let baseEntity = raw.canonicalJSONValue()
        let baseFP = raw.contentFingerprint()
        let sourceInstance = ReaderService.sourceInstanceLabel(client: client)
        let digest = previewDigest(
            sourceInstance: sourceInstance,
            spaceId: context.spaceDetail.id,
            categoryKey: context.categoryInfo.categoryKey,
            entityId: raw.id,
            field: receipt.field,
            oldValue: currentValue,
            oldValuePresent: currentPresent,
            newValue: restoreValue,
            baseEntity: baseEntity,
            baseEntityFingerprint: baseFP,
            schemaFingerprint: schemaFP
        )
        return WriteDiffProposal(
            sourceInstance: sourceInstance,
            spaceId: context.spaceDetail.id,
            spaceName: context.spaceDetail.name,
            categoryKey: context.categoryInfo.categoryKey,
            categoryName: context.categoryInfo.categoryName,
            entityId: raw.id,
            entityTitle: raw.title,
            field: receipt.field,
            fieldKind: fieldInfo.kind,
            oldValue: currentValue,
            oldValuePresent: currentPresent,
            newValue: restoreValue,
            baseEntity: baseEntity,
            baseEntityFingerprint: baseFP,
            schemaFingerprint: schemaFP,
            observedAt: observedAt,
            capability: client.writeCapability,
            previewDigest: digest,
            compensationOf: receipt.previewDigest
        )
    }

    // MARK: - Cancel (local only, zero writes)

    public static func cancel(proposalPath: String) throws -> WriteCancelReceipt {
        let proposal = try WriteDiffProposal.load(path: proposalPath)
        guard proposalDigestMatchesSelf(proposal) else {
            throw BridgeError(
                code: .previewConflict,
                message: "预览提案摘要与内容不一致（疑似被修改），拒绝取消收据",
                detail: "proposal_tampered"
            )
        }
        return WriteCancelReceipt(
            previewDigest: proposal.previewDigest,
            spaceId: proposal.spaceId,
            categoryKey: proposal.categoryKey,
            entityId: proposal.entityId,
            field: proposal.field
        )
    }

    // MARK: - Field, value, digest helpers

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
        let kind = prop["kind"]?.stringValue ?? ""
        if kind == "rollup" {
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
        guard ordinaryScalarKinds.contains(kind) else {
            throw BridgeError(
                code: .fieldNotWritable,
                message: "字段「\(field)」的类型「\(kind.isEmpty ? "未知" : kind)」不是普通单值字段，拒绝写入",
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

    private static func parseNewValue(input: NewValueInput, fieldInfo: FieldInfo) throws -> JSONValue {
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
        case .raw(let raw):
            switch fieldInfo.kind {
            case "number":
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
            case "boolean":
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

    private static func validateValue(_ value: JSONValue, fieldInfo: FieldInfo) throws {
        if value == .null {
            return
        }
        switch fieldInfo.kind {
        case "text", "url":
            guard case .string(let s) = value else {
                throw invalidValue("字段「\(fieldInfo.key)」需要文本值")
            }
            if fieldInfo.kind == "url" && s.isEmpty {
                throw invalidValue("链接字段不能为空（清空请用 null）")
            }
            if let maxLength = fieldInfo.maxLength, s.count > maxLength {
                throw invalidValue("文本长度超过 schema 允许的 \(maxLength) 个字符")
            }
        case "enum":
            guard case .string(let s) = value else {
                throw invalidValue("选项字段需要文本值")
            }
            if !fieldInfo.options.isEmpty && !fieldInfo.options.contains(s) {
                throw invalidValue("选项值不在 schema 允许的选项中")
            }
        case "date":
            guard case .string(let s) = value, isValidDateString(s) else {
                throw invalidValue("日期字段需要 YYYY-MM-DD")
            }
        case "number":
            switch value {
            case .int, .double:
                break
            default:
                throw invalidValue("数字字段需要数字值")
            }
        case "boolean":
            guard case .bool = value else {
                throw invalidValue("布尔字段需要 true/false")
            }
        default:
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

    static func previewDigest(
        sourceInstance: String,
        spaceId: String,
        categoryKey: String,
        entityId: String,
        field: String,
        oldValue: JSONValue,
        oldValuePresent: Bool,
        newValue: JSONValue,
        baseEntity: JSONValue,
        baseEntityFingerprint: String,
        schemaFingerprint: String
    ) -> String {
        let payload: JSONValue = .object([
            "version": .string("pa27.diff.v1"),
            "source_instance": .string(sourceInstance),
            "space_id": .string(spaceId),
            "category_key": .string(categoryKey),
            "entity_id": .string(entityId),
            "field": .string(field),
            "old_value": oldValue,
            "old_value_present": .bool(oldValuePresent),
            "new_value": newValue,
            "base_entity": baseEntity,
            "base_entity_fingerprint": .string(baseEntityFingerprint),
            "schema_fingerprint": .string(schemaFingerprint)
        ])
        return sha256Hex(payload.canonicalJSONString())
    }

    static func proposalDigestMatchesSelf(_ proposal: WriteDiffProposal) -> Bool {
        let recomputed = previewDigest(
            sourceInstance: proposal.sourceInstance,
            spaceId: proposal.spaceId,
            categoryKey: proposal.categoryKey,
            entityId: proposal.entityId,
            field: proposal.field,
            oldValue: proposal.oldValue,
            oldValuePresent: proposal.oldValuePresent,
            newValue: proposal.newValue,
            baseEntity: proposal.baseEntity,
            baseEntityFingerprint: proposal.baseEntityFingerprint,
            schemaFingerprint: proposal.schemaFingerprint
        )
        return recomputed == proposal.previewDigest
    }
}

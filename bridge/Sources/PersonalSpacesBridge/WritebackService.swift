import Foundation

public struct WritebackService {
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
        let fieldInfo = try WritePolicy.resolveWritableField(rawType: context.rawType, field: field)
        let newValue = try WritePolicy.parseNewValue(input: newValueInput, fieldInfo: fieldInfo)
        try WritePolicy.validateValue(newValue, fieldInfo: fieldInfo)

        let raw = try ReaderService.fetchVerifiedEntityById(
            client: client,
            spaceId: spaceId,
            categoryKey: categoryKey,
            entityId: entityId
        )
        let oldValue = raw.fieldValue(field)
        if oldValue.value == newValue {
            throw BridgeError(code: .invalidArguments, message: "新旧值相同，没有可预览的单字段差异", detail: "no_change")
        }
        return makeProposal(
            client: client,
            context: context,
            raw: raw,
            field: field,
            fieldInfo: fieldInfo,
            oldValue: oldValue,
            newValue: newValue,
            observedAt: observedAt,
            compensationOf: compensationOf
        )
    }

    private static func makeProposal(
        client: SpacesMCPClient,
        context: ReaderService.ResolvedCategoryContext,
        raw: ReaderService.RawEntity,
        field: String,
        fieldInfo: FieldInfo,
        oldValue: FieldValue,
        newValue: JSONValue,
        observedAt: String,
        compensationOf: String?
    ) -> WriteDiffProposal {
        let sourceInstance = ReaderService.sourceInstanceLabel(client: client)
        let schemaFP = WritePolicy.schemaFingerprint(
            spaceId: context.spaceDetail.id,
            spaceName: context.spaceDetail.name,
            categoryKey: context.categoryInfo.categoryKey,
            categoryName: context.categoryInfo.categoryName,
            rawType: context.rawType
        )
        let baseEntity = raw.canonicalJSONValue()
        let baseFP = raw.contentFingerprint()
        let digest = WritePolicy.previewDigest(DigestInput(
            sourceInstance: sourceInstance,
            spaceId: context.spaceDetail.id,
            categoryKey: context.categoryInfo.categoryKey,
            entityId: raw.id,
            field: field,
            oldValue: oldValue,
            newValue: newValue,
            baseEntity: baseEntity,
            baseEntityFingerprint: baseFP,
            schemaFingerprint: schemaFP
        ))
        return WriteDiffProposal(
            sourceInstance: sourceInstance,
            spaceId: context.spaceDetail.id,
            spaceName: context.spaceDetail.name,
            categoryKey: context.categoryInfo.categoryKey,
            categoryName: context.categoryInfo.categoryName,
            entityId: raw.id,
            entityTitle: raw.title,
            field: field,
            fieldKind: fieldInfo.kind.rawValue,
            oldValue: oldValue,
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

    static func validateConfirmRequest(
        proposalPath: String?,
        confirmExplicit: Bool,
        exclusiveTestCopy: Bool
    ) throws -> String {
        guard let proposalPath else {
            throw BridgeError(code: .invalidArguments, message: "write-confirm 必须提供 --proposal <file>")
        }
        guard confirmExplicit else {
            throw BridgeError(
                code: .confirmationRequired,
                message: "写回需要显式确认（--confirm）",
                detail: "confirmation_required"
            )
        }
        guard exclusiveTestCopy else {
            throw BridgeError(
                code: .exclusiveCopyRequired,
                message: "entity_write 为无条件写（无版本条件或幂等键）；共享目标必须停留在预览，未发送任何写入。仅一次性独占测试副本可演示，需显式 --exclusive-test-copy",
                detail: "unconditional_write_shared_target_preview_only"
            )
        }
        return proposalPath
    }

    public static func confirm(
        client: SpacesMCPClient,
        proposalPath: String,
        allowedPairs: [SpaceCategoryPair],
        timeoutMs: Int,
        observedAt: String,
        makeReadOnlyClient: () throws -> SpacesMCPClient
    ) throws -> WriteConfirmOutcome {
        let proposal = try WriteDiffProposal.load(path: proposalPath)
        guard WritePolicy.proposalDigestMatchesSelf(proposal) else {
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
        let fieldInfo = try WritePolicy.resolveWritableField(rawType: context.rawType, field: proposal.field)
        try WritePolicy.validateValue(proposal.newValue, fieldInfo: fieldInfo)
        let schemaFP = WritePolicy.schemaFingerprint(
            spaceId: context.spaceDetail.id,
            spaceName: context.spaceDetail.name,
            categoryKey: context.categoryInfo.categoryKey,
            categoryName: context.categoryInfo.categoryName,
            rawType: context.rawType
        )
        let currentRaw = try ReaderService.fetchVerifiedEntityById(
            client: client,
            spaceId: proposal.spaceId,
            categoryKey: proposal.categoryKey,
            entityId: proposal.entityId
        )
        let sourceInstance = ReaderService.sourceInstanceLabel(client: client)
        let currentDigest = WritePolicy.previewDigest(DigestInput(
            sourceInstance: sourceInstance,
            spaceId: proposal.spaceId,
            categoryKey: proposal.categoryKey,
            entityId: currentRaw.id,
            field: proposal.field,
            oldValue: currentRaw.fieldValue(proposal.field),
            newValue: proposal.newValue,
            baseEntity: currentRaw.canonicalJSONValue(),
            baseEntityFingerprint: currentRaw.contentFingerprint(),
            schemaFingerprint: schemaFP
        ))

        guard let baseRaw = ReaderService.parseRawEntity(proposal.baseEntity) else {
            throw BridgeError(
                code: .previewConflict,
                message: "预览提案缺少可校验的基线条目快照",
                detail: "proposal_tampered"
            )
        }
        let expectedPost = baseRaw.settingField(proposal.field, to: proposal.newValue)

        if currentDigest != proposal.previewDigest {
            // Not the previewed pre-state. Could be an idempotent replay of the same request.
            if sourceInstance == proposal.sourceInstance,
               schemaFP == proposal.schemaFingerprint,
               currentRaw.matchesExpectedContent(of: expectedPost) {
                let summary = makeReadbackSummary(base: baseRaw, actual: currentRaw, field: proposal.field, expectedNewValue: proposal.newValue)
                let result = makeConfirmResult(
                    proposal: proposal,
                    status: .alreadyApplied,
                    verified: true,
                    writeAttempted: false,
                    writeCallsSent: 0,
                    transport: .none,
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

        var transport: WriteTransport = .response
        var writeError: String?
        var writeServerError: BridgeError?
        do {
            let outcome = try client.callEntityWriteTool(arguments: writeArguments, timeoutMs: timeoutMs)
            switch outcome {
            case .response:
                transport = .response
            case .serverError(let err):
                transport = .serverError
                writeServerError = err
                writeError = "\(err.code.rawValue): \(err.message)"
            case .timedOut:
                transport = .timedOut
            case .connectionClosed(let detail):
                transport = .connectionClosed
                writeError = detail
            }
        } catch let err as BridgeError {
            transport = .sendError
            writeError = "\(err.code.rawValue): \(err.message)"
        } catch {
            transport = .sendError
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
            readbackRaw = try ReaderService.fetchVerifiedEntityById(
                client: rb,
                spaceId: proposal.spaceId,
                categoryKey: proposal.categoryKey,
                entityId: proposal.entityId
            )
        } catch let err as BridgeError {
            readbackError = "\(err.code.rawValue): \(err.message)"
        } catch {
            readbackError = SpacesMCPClient.redactPaths(error.localizedDescription)
        }

        if let readbackRaw {
            let summary = makeReadbackSummary(base: baseRaw, actual: readbackRaw, field: proposal.field, expectedNewValue: proposal.newValue)
            if summary.matchesExpected {
                let result = makeConfirmResult(
                    proposal: proposal,
                    status: .verified,
                    verified: true,
                    writeAttempted: true,
                    writeCallsSent: writeCallsSent,
                    transport: transport,
                    writeToolArguments: writeArgsJSON,
                    writeError: writeError,
                    readback: summary,
                    readbackError: nil,
                    observedAt: observedAt,
                    message: transport == .response ? "写入后已通过独立回读核实" : "写入响应不确定/丢失，已先回读并核实，未盲重试"
                )
                return WriteConfirmOutcome(result: result, exitCode: 0)
            }
        }

        if transport == .serverError {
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
        let result = makeConfirmResult(
            proposal: proposal,
            status: .unknown,
            verified: false,
            writeAttempted: transport != .sendError,
            writeCallsSent: writeCallsSent,
            transport: transport,
            writeToolArguments: writeArgsJSON,
            writeError: writeError,
            readback: readbackSummary,
            readbackError: readbackError,
            observedAt: observedAt,
            message: "写入结果未知：已先独立回读但状态与预期不一致，已停止且零盲重试"
        )
        return WriteConfirmOutcome(result: result, exitCode: BridgeErrorCode.writeOutcomeUnknown.exitCode)
    }

    private static func makeConfirmResult(
        proposal: WriteDiffProposal,
        status: WriteStatus,
        verified: Bool,
        writeAttempted: Bool,
        writeCallsSent: Int,
        transport: WriteTransport,
        writeToolArguments: JSONValue?,
        writeError: String?,
        readback: WriteReadbackSummary?,
        readbackError: String?,
        observedAt: String,
        message: String?
    ) -> WriteConfirmResult {
        WriteConfirmResult(
            status: status,
            verified: verified,
            previewDigest: proposal.previewDigest,
            spaceId: proposal.spaceId,
            spaceName: proposal.spaceName,
            categoryKey: proposal.categoryKey,
            categoryName: proposal.categoryName,
            entityId: proposal.entityId,
            field: proposal.field,
            oldValue: proposal.oldValue,
            newValue: proposal.newValue,
            writeAttempted: writeAttempted,
            writeCallsSent: writeCallsSent,
            writeTransport: transport,
            writeToolArguments: writeToolArguments,
            writeError: writeError,
            readback: readback,
            readbackError: readbackError,
            observedAt: observedAt,
            message: message
        )
    }

    static func makeReadbackSummary(
        base: ReaderService.RawEntity,
        actual: ReaderService.RawEntity,
        field: String,
        expectedNewValue: JSONValue
    ) -> WriteReadbackSummary {
        let expected = base.settingField(field, to: expectedNewValue)
        let changed = actual.changedFieldKeys(from: base)
        var entityObj = actual.canonicalJSONValue().objectValue ?? [:]
        entityObj["fingerprint"] = .string(actual.contentFingerprint())
        return WriteReadbackSummary(
            entity: .object(entityObj),
            matchesExpected: actual.matchesExpectedContent(of: expected),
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
        let oldValue: FieldValue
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
              let statusRaw = root["status"]?.stringValue,
              let status = WriteStatus(rawValue: statusRaw),
              status == .verified || status == .alreadyApplied,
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
            oldValue: FieldValue(value: oldValuePresent ? oldValue : .null, present: oldValuePresent),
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
        let fieldInfo = try WritePolicy.resolveWritableField(rawType: context.rawType, field: receipt.field)
        let restoreValue = receipt.oldValue.value
        try WritePolicy.validateValue(restoreValue, fieldInfo: fieldInfo)

        let raw: ReaderService.RawEntity
        do {
            raw = try ReaderService.fetchVerifiedEntityById(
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
        let currentField = raw.fieldValue(receipt.field)
        guard currentField.value == receipt.newValue else {
            throw BridgeError(
                code: .compensationConflict,
                message: "补偿冲突：目标字段当前值已不是先前写入的值，禁止覆盖他人修改",
                detail: "compensation_target_changed"
            )
        }
        if currentField.value == restoreValue {
            throw BridgeError(code: .invalidArguments, message: "补偿前后值相同，没有可预览的差异", detail: "no_change")
        }
        return makeProposal(
            client: client,
            context: context,
            raw: raw,
            field: receipt.field,
            fieldInfo: fieldInfo,
            oldValue: currentField,
            newValue: restoreValue,
            observedAt: observedAt,
            compensationOf: receipt.previewDigest
        )
    }

    // MARK: - Cancel (local only, zero writes)

    public static func cancel(proposalPath: String) throws -> WriteCancelReceipt {
        let proposal = try WriteDiffProposal.load(path: proposalPath)
        guard WritePolicy.proposalDigestMatchesSelf(proposal) else {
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
}

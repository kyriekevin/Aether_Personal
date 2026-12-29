import Foundation

public enum OutputFormat: String {
    case text
    case json
}

public struct BridgeCLI {
    public static func run(arguments: [String]) -> Int32 {
        var format: OutputFormat = .text

        // Peek --format early so errors match requested output format
        if let idx = arguments.firstIndex(of: "--format"), idx + 1 < arguments.count,
           let parsed = OutputFormat(rawValue: arguments[idx + 1]) {
            format = parsed
        }

        do {
            return try execute(arguments: arguments, format: format)
        } catch let err as BridgeError {
            emitError(err, format: format)
            return err.code.exitCode
        } catch {
            let wrapped = BridgeError(
                code: .backendError,
                message: "未预期错误",
                detail: SpacesMCPClient.redactPaths(error.localizedDescription)
            )
            emitError(wrapped, format: format)
            return wrapped.code.exitCode
        }
    }

    private static func execute(arguments: [String], format: OutputFormat) throws -> Int32 {
        guard let subcommand = arguments.first else {
            throw BridgeError(code: .invalidArguments, message: usageText())
        }
        if subcommand == "-h" || subcommand == "--help" || subcommand == "help" {
            writeStdout(usageText() + "\n")
            return 0
        }

        var dataDir: String?
        var explicitSpacesBin: String?
        var spaceId: String?
        var categoryKey: String?
        var entityId: String?
        var allows: [SpaceCategoryPair] = []
        var allowFields: [String]?
        var pageSize: Int = 20
        var requestedPage: Int?
        var outPath: String?
        var auditLogPath: String?
        var clockOverride: String?
        var fieldKey: String?
        var valueRaw: String?
        var valueJSON: String?
        var proposalPath: String?
        var receiptPath: String?
        var confirmFlag = false
        var exclusiveTestCopy = false
        var writeTimeoutMs = 5000
        var datasetPath: String?
        var envelopePath: String?
        var peerDeviceId: String?
        var peerDisplayName: String?
        var recipientDeviceId: String?
        var pairingSecretHex: String?
        var exchangeVersion: Int = 1
        var transferBatchId: String?
        var exchangeHost: String = "127.0.0.1"
        var exchangePort: UInt16?
        var truncateBytes: Int?

        var i = 1
        while i < arguments.count {
            let arg = arguments[i]
            func nextValue(_ flag: String) throws -> String {
                i += 1
                guard i < arguments.count else {
                    throw BridgeError(code: .invalidArguments, message: "参数 \(flag) 缺少取值")
                }
                return arguments[i]
            }

            switch arg {
            case "--data":
                dataDir = try nextValue(arg)
            case "--spaces-bin":
                explicitSpacesBin = try nextValue(arg)
            case "--space":
                spaceId = try nextValue(arg)
            case "--category":
                categoryKey = try nextValue(arg)
            case "--id":
                entityId = try nextValue(arg)
            case "--allow":
                let raw = try nextValue(arg)
                allows.append(try SpaceCategoryPair.parse(raw))
            case "--allow-fields":
                let raw = try nextValue(arg)
                let parsed = raw.split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                if allowFields == nil {
                    allowFields = parsed
                } else {
                    allowFields?.append(contentsOf: parsed)
                }
            case "--page-size":
                let raw = try nextValue(arg)
                guard let parsed = Int(raw) else {
                    throw BridgeError(code: .invalidArguments, message: "--page-size 必须是整数")
                }
                pageSize = parsed
            case "--page":
                let raw = try nextValue(arg)
                guard let parsed = Int(raw) else {
                    throw BridgeError(code: .invalidArguments, message: "--page 必须是整数")
                }
                requestedPage = parsed
            case "--format":
                let raw = try nextValue(arg)
                guard OutputFormat(rawValue: raw) != nil else {
                    throw BridgeError(code: .invalidArguments, message: "--format 仅支持 text 或 json")
                }
            case "--out":
                outPath = try nextValue(arg)
            case "--audit-log":
                auditLogPath = try nextValue(arg)
            case "--clock":
                clockOverride = try nextValue(arg)
            case "--field":
                fieldKey = try nextValue(arg)
            case "--value":
                valueRaw = try nextValue(arg)
            case "--value-json":
                valueJSON = try nextValue(arg)
            case "--proposal":
                proposalPath = try nextValue(arg)
            case "--receipt":
                receiptPath = try nextValue(arg)
            case "--confirm":
                confirmFlag = true
            case "--exclusive-test-copy":
                exclusiveTestCopy = true
            case "--write-timeout-ms":
                let raw = try nextValue(arg)
                guard let parsed = Int(raw), parsed > 0 else {
                    throw BridgeError(code: .invalidArguments, message: "--write-timeout-ms 必须是正整数")
                }
                writeTimeoutMs = parsed
            case "--dataset":
                datasetPath = try nextValue(arg)
            case "--envelope":
                envelopePath = try nextValue(arg)
            case "--peer-device-id":
                peerDeviceId = try nextValue(arg)
            case "--peer-name":
                peerDisplayName = try nextValue(arg)
            case "--recipient-device-id":
                recipientDeviceId = try nextValue(arg)
            case "--pairing-secret":
                pairingSecretHex = try nextValue(arg)
            case "--version":
                let raw = try nextValue(arg)
                guard let parsed = Int(raw), parsed >= 1 else {
                    throw BridgeError(code: .invalidArguments, message: "--version 必须是大于等于 1 的整数")
                }
                exchangeVersion = parsed
            case "--batch-id":
                transferBatchId = try nextValue(arg)
            case "--host":
                exchangeHost = try nextValue(arg)
            case "--port":
                let raw = try nextValue(arg)
                guard let parsed = UInt16(raw), parsed > 0 else {
                    throw BridgeError(code: .invalidArguments, message: "--port 必须是有效端口号")
                }
                exchangePort = parsed
            case "--truncate-bytes":
                let raw = try nextValue(arg)
                guard let parsed = Int(raw), parsed >= 0 else {
                    throw BridgeError(code: .invalidArguments, message: "--truncate-bytes 必须是非负整数")
                }
                truncateBytes = parsed
            case "--track", "--allow-track":
                throw BridgeError(
                    code: .invalidArguments,
                    message: "禁止使用 track 名称作为业务空间授权；请显式指定 --allow <space_id>:<category_key>"
                )
            default:
                throw BridgeError(code: .invalidArguments, message: "未知参数：\(arg)")
            }
            i += 1
        }

        if subcommand == "exchange-prepare" || subcommand == "exchange-send" {
            return try executePairedExchange(
                subcommand: subcommand,
                format: format,
                datasetPath: datasetPath,
                envelopePath: envelopePath,
                categoryKey: categoryKey,
                allowFields: allowFields,
                peerDeviceId: peerDeviceId,
                peerDisplayName: peerDisplayName,
                recipientDeviceId: recipientDeviceId,
                pairingSecretHex: pairingSecretHex,
                packageVersion: exchangeVersion,
                transferBatchId: transferBatchId,
                clockOverride: clockOverride,
                host: exchangeHost,
                port: exchangePort,
                truncateBytes: truncateBytes,
                outPath: outPath
            )
        }

        guard let dataDir else {
            throw BridgeError(code: .invalidArguments, message: "必须显式提供隔离数据目录 --data <dir>")
        }

        if subcommand == "write-cancel" {
            guard let proposalPath else {
                throw BridgeError(code: .invalidArguments, message: "write-cancel 必须提供 --proposal <file>")
            }
            let receipt = try WritebackService.cancel(proposalPath: proposalPath)
            let output = try renderWriteCancel(receipt, format: format)
            if let auditLogPath {
                try? writeAuditLog([], to: auditLogPath)
            }
            try emitOutput(output, outPath: outPath)
            return 0
        }

        let writeConfirmProposalPath: String
        if subcommand == "write-confirm" {
            writeConfirmProposalPath = try WritebackService.validateConfirmRequest(
                proposalPath: proposalPath,
                confirmExplicit: confirmFlag,
                exclusiveTestCopy: exclusiveTestCopy
            )
        } else {
            writeConfirmProposalPath = ""
        }

        let spacesBin: String
        if let explicitSpacesBin {
            spacesBin = SpacesMCPClient.expandTildeAgainstRealHome(explicitSpacesBin)
        } else {
            spacesBin = try SpacesMCPClient.resolveDefaultSpacesBinaryPath()
        }

        let observedAt = try ReaderService.makeObservedAt(overrideClock: clockOverride)
        let client = try SpacesMCPClient(
            binaryPath: spacesBin,
            dataDirectory: dataDir,
            allowingWrites: subcommand == "write-confirm"
        )
        defer {
            if let auditLogPath {
                try? writeAuditLog(client.auditLog, to: auditLogPath)
            }
            client.close()
        }

        try client.handshake()

        let output: String
        var finalExitCode: Int32 = 0
        switch subcommand {
        case "categories":
            let result = try ReaderService.listCategories(
                client: client,
                allowedPairs: allows,
                observedAt: observedAt
            )
            output = try renderCategories(result, format: format)

        case "preview":
            guard let spaceId, let categoryKey else {
                throw BridgeError(code: .invalidArguments, message: "preview 必须同时提供 --space 与 --category")
            }
            let result = try ReaderService.previewCategory(
                client: client,
                spaceId: spaceId,
                categoryKey: categoryKey,
                allowedPairs: allows,
                allowedFields: allowFields,
                pageSize: pageSize,
                requestedPage: requestedPage,
                observedAt: observedAt
            )
            output = try renderPreview(result, format: format)

        case "lookup":
            guard let spaceId, let categoryKey, let entityId else {
                throw BridgeError(code: .invalidArguments, message: "lookup 必须提供 --space、--category 与 --id")
            }
            let result = try ReaderService.lookupEntity(
                client: client,
                spaceId: spaceId,
                categoryKey: categoryKey,
                entityId: entityId,
                allowedPairs: allows,
                allowedFields: allowFields,
                observedAt: observedAt
            )
            output = try renderLookup(result, format: format)

        case "write-preview":
            guard let spaceId, let categoryKey, let entityId, let fieldKey else {
                throw BridgeError(
                    code: .invalidArguments,
                    message: "write-preview 必须提供 --space、--category、--id 与 --field"
                )
            }
            guard (valueRaw == nil) != (valueJSON == nil) else {
                throw BridgeError(
                    code: .invalidArguments,
                    message: "write-preview 必须且只能提供 --value 或 --value-json 之一"
                )
            }
            let input: NewValueInput = valueJSON.map(NewValueInput.json) ?? .text(valueRaw ?? "")
            let result = try WritebackService.preview(
                client: client,
                allowedPairs: allows,
                spaceId: spaceId,
                categoryKey: categoryKey,
                entityId: entityId,
                field: fieldKey,
                newValueInput: input,
                observedAt: observedAt
            )
            output = try renderWritePreview(result, format: format)

        case "write-confirm":
            let outcome = try WritebackService.confirm(
                client: client,
                proposalPath: writeConfirmProposalPath,
                allowedPairs: allows,
                timeoutMs: writeTimeoutMs,
                observedAt: observedAt,
                makeReadOnlyClient: {
                    try SpacesMCPClient(binaryPath: spacesBin, dataDirectory: dataDir)
                }
            )
            output = try renderWriteConfirm(outcome.result, format: format)
            finalExitCode = outcome.exitCode

        case "write-compensate":
            guard let receiptPath else {
                throw BridgeError(code: .invalidArguments, message: "write-compensate 必须提供 --receipt <file>")
            }
            let result = try WritebackService.compensatePreview(
                client: client,
                receiptPath: receiptPath,
                allowedPairs: allows,
                observedAt: observedAt
            )
            output = try renderWritePreview(result, format: format)

        default:
            throw BridgeError(code: .invalidArguments, message: "未知子命令：\(subcommand)\n\n" + usageText())
        }

        try emitOutput(output, outPath: outPath)
        return finalExitCode
    }

    // MARK: - Rendering

    private static func renderJSON(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    private static func renderCategories(_ result: CategoriesResult, format: OutputFormat) throws -> String {
        if format == .json {
            return try renderJSON(result.toJSONObject())
        }
        var lines: [String] = []
        lines.append("【已授权分类列表】非事务快照 | 观测时刻：\(result.observedAt)")
        lines.append("来源实例：\(result.sourceInstance)")
        if result.categories.isEmpty {
            lines.append("（当前授权范围内无匹配分类）")
        } else {
            for cat in result.categories {
                let propNames = cat.props.map { "\($0.name)(\($0.key))" }.joined(separator: "、")
                lines.append("- 空间：\(cat.spaceName) [\(cat.spaceId)] / 分类：\(cat.categoryName) [\(cat.categoryKey)] | 条目数：\(cat.count)")
                if !propNames.isEmpty {
                    lines.append("  许可填写项：\(propNames)")
                }
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func renderPreview(_ result: PreviewResult, format: OutputFormat) throws -> String {
        if format == .json {
            return try renderJSON(result.toJSONObject())
        }
        var lines: [String] = []
        let pageSummary: String
        if let page = result.page {
            pageSummary = "第 \(page) / \(result.totalPages) 页"
        } else {
            pageSummary = "全部（共 \(result.totalPages) 页）"
        }
        lines.append("【分类只读预览】\(result.spaceName) / \(result.categoryName)（非事务快照，已通过 \(result.verificationRounds) 轮完整复扫一致校验）")
        lines.append("总数：\(result.total) | \(pageSummary) | 页长：\(result.pageSize) | 分页数：\(result.pagesFetched) | 观测时刻：\(result.observedAt)")
        lines.append("内容指纹：\(result.contentFingerprint)")
        lines.append("许可填写项：\(result.permittedFields.isEmpty ? "（无）" : result.permittedFields.joined(separator: ", "))")
        lines.append("")
        if result.total == 0 {
            lines.append("（该分类当前无条目）")
        } else if result.entities.isEmpty {
            let requested = result.page ?? 1
            lines.append("（页码越界：请求第 \(requested) 页，当前共 \(result.totalPages) 页 / \(result.total) 条）")
        } else {
            let baseOffset = ((result.page ?? 1) - 1) * result.pageSize
            for (idx, e) in result.entities.enumerated() {
                let globalIndex = baseOffset + idx + 1
                lines.append("[\(globalIndex)] 标题：\(e.title) | ID：\(e.id) | 状态：\(e.status) (\(e.phase))")
                let sortedKeys = e.values.keys.sorted()
                if !sortedKeys.isEmpty {
                    let vals = sortedKeys.map { "\($0)=\(e.values[$0]?.displayString ?? "")" }.joined(separator: ", ")
                    lines.append("    填写项：\(vals)")
                }
                lines.append("    出处：\(e.provenance.sourceInstance) | \(e.provenance.spaceId)/\(e.provenance.categoryKey)/\(e.provenance.entityId) | 指纹：\(e.provenance.fingerprint.prefix(16))")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func renderWriteConfirm(_ result: WriteConfirmResult, format: OutputFormat) throws -> String {
        if format == .json {
            return try renderJSON(result.toJSONObject())
        }
        let statusLabel: String
        switch result.status {
        case .verified: statusLabel = "已核实 (verified)"
        case .alreadyApplied: statusLabel = "已核实（此前已完成，未重发）(already_applied)"
        case .unknown: statusLabel = "结果未知 (unknown)"
        }
        var lines: [String] = []
        lines.append("【单字段写回回执】状态：\(statusLabel)")
        lines.append("目标：\(result.spaceName) / \(result.categoryName) / \(result.entityId) | 字段：\(result.field)")
        lines.append("变更：\(result.oldValue.present ? result.oldValue.value.displayString : "（未设置）") → \(result.newValue == .null ? "（清空）" : result.newValue.displayString)")
        lines.append("预览摘要：\(result.previewDigest)")
        lines.append("写入调用：\(result.writeCallsSent) 次 | 传输：\(result.writeTransport.rawValue) | 重试：否")
        if let readback = result.readback {
            let changed = readback.changedFields.isEmpty ? "（无）" : readback.changedFields.joined(separator: ", ")
            lines.append("独立回读：\(readback.matchesExpected ? "与预期一致" : "与预期不一致") | 变更字段：\(changed)")
        } else if let readbackError = result.readbackError {
            lines.append("独立回读失败：\(readbackError)")
        }
        if let message = result.message {
            lines.append(message)
        }
        if result.status == .unknown {
            lines.append("不确定时已停止：未盲重试；请人工检查后再决定是否重新预览")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func renderWriteCancel(_ result: WriteCancelReceipt, format: OutputFormat) throws -> String {
        if format == .json {
            return try renderJSON(result.toJSONObject())
        }
        var lines: [String] = []
        lines.append("【已取消预览提案】状态：已取消（canceled）")
        lines.append("目标：\(result.spaceId) / \(result.categoryKey) / \(result.entityId) | 字段：\(result.field)")
        lines.append("预览摘要：\(result.previewDigest)")
        lines.append("写入次数：0；状态未改变（未发送任何写入）")
        return lines.joined(separator: "\n") + "\n"
    }

    private static func renderWritePreview(_ result: WriteDiffProposal, format: OutputFormat) throws -> String {
        if format == .json {
            return try renderJSON(result.toJSONObject())
        }
        var lines: [String] = []
        lines.append("【单字段差异预览】\(result.spaceName) / \(result.categoryName) | 条目：\(result.entityTitle)（\(result.entityId)）")
        lines.append("字段：\(result.field)（\(result.fieldKind)）")
        lines.append("旧值：\(result.oldValue.present ? result.oldValue.value.displayString : "（未设置）")")
        lines.append("新值：\(result.newValue == .null ? "（清空）" : result.newValue.displayString)")
        lines.append("预览摘要：\(result.previewDigest)")
        lines.append("来源实例：\(result.sourceInstance) | 观测时刻：\(result.observedAt)")
        if result.capability.conditionalWriteSupported {
            lines.append("写入能力：支持条件写")
        } else {
            lines.append("写入能力：仅无条件写（entity_write 无条件参数或幂等键）；共享目标只停留在此预览，不宣称支持共享写")
        }
        if let compensationOf = result.compensationOf {
            lines.append("补偿预览：针对先前写回 \(compensationOf) 的独立补偿写入（绝不调用删除）")
        }
        lines.append("状态：仅预览，尚未写入；需另一次显式确认（--confirm --exclusive-test-copy）")
        return lines.joined(separator: "\n") + "\n"
    }

    private static func renderLookup(_ result: LookupResult, format: OutputFormat) throws -> String {
        if format == .json {
            return try renderJSON(result.toJSONObject())
        }
        let e = result.entity
        var lines: [String] = []
        lines.append("【条目出处详情】\(result.spaceName) / \(result.categoryName)（非事务快照，已通过 \(result.verificationRounds) 轮复扫一致校验）")
        lines.append("条目 ID：\(e.id)")
        lines.append("标题：\(e.title)")
        lines.append("状态：\(e.status) (\(e.phase))")
        let sortedKeys = e.values.keys.sorted()
        if !sortedKeys.isEmpty {
            lines.append("许可填写项：")
            for k in sortedKeys {
                lines.append("  - \(k): \(e.values[k]?.displayString ?? "")")
            }
        }
        lines.append("出处来源键：")
        lines.append("  - 来源实例：\(e.provenance.sourceInstance)")
        lines.append("  - 空间 ID：\(e.provenance.spaceId)")
        lines.append("  - 分类键：\(e.provenance.categoryKey)")
        lines.append("  - 条目 ID：\(e.provenance.entityId)")
        lines.append("  - 内容指纹：\(e.provenance.fingerprint)")
        lines.append("  - 观测时刻：\(e.provenance.observedAt)")
        return lines.joined(separator: "\n") + "\n"
    }

    private static func emitError(_ error: BridgeError, format: OutputFormat) {
        if format == .json {
            var errObj: [String: Any] = [
                "code": error.code.rawValue,
                "exit_code": Int(error.code.exitCode),
                "message": error.message
            ]
            if let detail = error.detail {
                errObj["detail"] = detail
            }
            let payload: [String: Any] = ["error": errObj]
            if let rendered = try? renderJSON(payload) {
                writeStdout(rendered)
            }
        } else {
            var line = "错误 [\(error.code.rawValue)]: \(error.message)\n"
            if let detail = error.detail {
                line += "详情：\(detail)\n"
            }
            writeStdout(line)
        }
        writeStderr("[\(error.code.rawValue)] \(error.message)\n")
    }

    private static func emitOutput(_ output: String, outPath: String?) throws {
        if let outPath {
            try writeAtomically(output, to: outPath)
        }
        writeStdout(output)
    }

    private static func writeAtomically(_ content: String, to path: String) throws {
        let dest = URL(fileURLWithPath: path)
        let parent = dest.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        try Data(content.utf8).write(to: dest, options: .atomic)
    }

    private static func writeAuditLog(_ entries: [AuditEntry], to path: String) throws {
        var lines: [String] = []
        for entry in entries {
            let data = try JSONSerialization.data(withJSONObject: entry.toJSONObject(), options: [.sortedKeys])
            lines.append(String(decoding: data, as: UTF8.self))
        }
        try writeAtomically(lines.joined(separator: "\n") + "\n", to: path)
    }

    private static func writeStdout(_ s: String) {
        FileHandle.standardOutput.write(Data(s.utf8))
    }

    private static func writeStderr(_ s: String) {
        FileHandle.standardError.write(Data(s.utf8))
    }

    private static func executePairedExchange(
        subcommand: String,
        format: OutputFormat,
        datasetPath: String?,
        envelopePath: String?,
        categoryKey: String?,
        allowFields: [String]?,
        peerDeviceId: String?,
        peerDisplayName: String?,
        recipientDeviceId: String?,
        pairingSecretHex: String?,
        packageVersion: Int,
        transferBatchId: String?,
        clockOverride: String?,
        host: String,
        port: UInt16?,
        truncateBytes: Int?,
        outPath: String?
    ) throws -> Int32 {
        let envelope: BridgeExchangeEnvelope
        if let envelopePath {
            try PairedExchangeBridgeService.assertSyntheticPathAllowed(envelopePath)
            let data = try Data(contentsOf: URL(fileURLWithPath: SpacesMCPClient.expandTildeAgainstRealHome(envelopePath)))
            do {
                envelope = try JSONDecoder().decode(BridgeExchangeEnvelope.self, from: data)
            } catch {
                throw BridgeError(code: .invalidSchema, message: "无法解析加密传输信封文件")
            }
        } else {
            guard let datasetPath,
                  let categoryKey,
                  let peerDeviceId,
                  let recipientDeviceId,
                  let pairingSecretHex else {
                throw BridgeError(
                    code: .invalidArguments,
                    message: "\(subcommand) 必须提供 --dataset、--category、--peer-device-id、--recipient-device-id 与 --pairing-secret（或 --envelope）"
                )
            }
            try PairedExchangeBridgeService.assertSyntheticPathAllowed(datasetPath)
            let data = try Data(contentsOf: URL(fileURLWithPath: SpacesMCPClient.expandTildeAgainstRealHome(datasetPath)))
            let dataset = try BridgeExchangeDataset.parse(data: data)
            let observedAtOverride: String? = try clockOverride.map { try ReaderService.makeObservedAt(overrideClock: $0) }
            envelope = try PairedExchangeBridgeService.sealEnvelope(
                dataset: dataset,
                selectedCategoryKey: categoryKey,
                allowedFields: allowFields ?? [],
                senderDeviceId: peerDeviceId,
                senderDisplayName: peerDisplayName ?? peerDeviceId,
                recipientDeviceId: recipientDeviceId,
                pairingSecretHex: pairingSecretHex,
                packageVersion: packageVersion,
                transferBatchId: transferBatchId ?? UUID().uuidString.lowercased(),
                observedAtOverride: observedAtOverride
            )
        }

        if subcommand == "exchange-prepare" {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let envData = try encoder.encode(envelope)
            let envText = String(decoding: envData, as: UTF8.self) + "\n"
            if let outPath {
                try writeAtomically(envText, to: outPath)
            }
            if format == .json {
                writeStdout(envText)
            } else {
                let code = pairingSecretHex.map {
                    PairedExchangeBridgeService.verificationCode(peerDeviceId: envelope.header.senderDeviceId, pairingSecretHex: $0)
                } ?? "（已有信封）"
                let summary = """
                【单分类加密传输信封已就绪】
                目标设备：\(envelope.header.recipientDeviceId) | 发送设备：\(envelope.header.senderDisplayName)（核对码 \(code)）
                分类：\(envelope.header.categoryName) [\(envelope.header.categoryKey)] | 第 \(envelope.header.packageVersion) 版 | 条目：\(envelope.header.entryCount) 条
                允许填写项：\(envelope.header.allowedFields.joined(separator: ", "))
                批次：\(envelope.header.transferBatchId)
                """
                writeStdout(summary + "\n")
            }
            return 0
        }

        guard let port else {
            throw BridgeError(code: .invalidArguments, message: "exchange-send 必须提供 --port <port>")
        }
        let ack = try PairedExchangeBridgeService.sendEnvelopeOverLoopback(
            envelope,
            host: host,
            port: port,
            truncateAfterBytes: truncateBytes
        )
        let ackObj: [String: Any] = [
            "status": ack.status,
            "code": ack.code ?? NSNull(),
            "message": ack.message,
            "transfer_batch_id": ack.transferBatchId ?? envelope.header.transferBatchId,
            "package_version": ack.packageVersion ?? envelope.header.packageVersion
        ]
        if format == .json {
            let rendered = try renderJSON(ackObj)
            try emitOutput(rendered, outPath: outPath)
        } else {
            let text = "【本机回环传输回执】状态：\(ack.status) | \(ack.message)\n"
            try emitOutput(text, outPath: outPath)
        }
        return (ack.status == "staged_for_approval" || ack.status == "duplicate_staged") ? 0 : 1
    }

    private static func usageText() -> String {
        """
        pa-bridge — Mac 只读 Persona Spaces 读桥（仅限显式隔离数据源）

        用法：
          pa-bridge categories     --data <dir> --allow <space>:<category> [--allow ...] [--format text|json]
          pa-bridge preview        --data <dir> --space <space> --category <category> --allow <space>:<category> [--page-size <n>] [--page <n>] [--allow-fields <k1,k2>] [--out <file>] [--format text|json]
          pa-bridge lookup         --data <dir> --space <space> --category <category> --id <entity_id> --allow <space>:<category> [--allow-fields <k1,k2>] [--out <file>] [--format text|json]
          pa-bridge write-preview  --data <dir> --space <space> --category <category> --id <entity_id> --allow <space>:<category> --field <key> (--value <text> | --value-json <json>) [--out <proposal.json>] [--format text|json]
          pa-bridge write-cancel   --data <dir> --proposal <proposal.json> [--format text|json]
          pa-bridge write-confirm  --data <dir> --proposal <proposal.json> --allow <space>:<category> --confirm --exclusive-test-copy [--write-timeout-ms <ms>] [--out <receipt.json>] [--format text|json]
          pa-bridge write-compensate --data <dir> --receipt <receipt.json> --allow <space>:<category> [--out <proposal.json>] [--format text|json]
          pa-bridge exchange-prepare --dataset <synthetic.json> --category <key> --allow-fields <k1,k2> --peer-device-id <id> --peer-name <name> --recipient-device-id <id> --pairing-secret <hex> [--version <n>] [--batch-id <id>] [--out <envelope.json>] [--format text|json]
          pa-bridge exchange-send   --host 127.0.0.1 --port <port> (--envelope <envelope.json> | --dataset <synthetic.json> --category <key> ...) [--truncate-bytes <n>] [--format text|json]

        可选参数：
          --spaces-bin <path>   指定 Spaces 二进制路径（默认优先 PERSONA_SPACES_BIN，其次自动发现本机最新已安装版本）
          --audit-log <path>    输出只读 MCP 调用审计日志（JSONL）
          --clock <iso8601>     指定固定观测时刻（用于可复现测试）
        """
    }
}

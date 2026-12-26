import Foundation

public enum OutputFormat: String {
    case text
    case json
}

public struct BridgeCLI {
    public static let defaultSpacesBinaryPath: String = {
        if let envBin = ProcessInfo.processInfo.environment["PERSONA_SPACES_BIN"],
           !envBin.isEmpty {
            return envBin
        }
        if let pw = getpwuid(getuid()), let homeCStr = pw.pointee.pw_dir {
            let realHome = String(cString: homeCStr)
            return URL(fileURLWithPath: realHome)
                .appendingPathComponent(".persona/extensions/installed/spaces/0.8.0/bin/spaces-darwin-arm64")
                .path
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".persona/extensions/installed/spaces/0.8.0/bin/spaces-darwin-arm64")
            .path
    }()

    public static func run(arguments: [String]) -> Int32 {
        var format: OutputFormat = .text

        // Peek --format early so errors match requested output format
        if let idx = arguments.firstIndex(of: "--format"), idx + 1 < arguments.count,
           let parsed = OutputFormat(rawValue: arguments[idx + 1]) {
            format = parsed
        }

        do {
            try execute(arguments: arguments, format: format)
            return 0
        } catch let err as BridgeError {
            emitError(err, format: format)
            return err.code.exitCode
        } catch {
            let wrapped = BridgeError(
                code: .backendError,
                message: "未预期错误",
                detail: error.localizedDescription
            )
            emitError(wrapped, format: format)
            return wrapped.code.exitCode
        }
    }

    private static func execute(arguments: [String], format: OutputFormat) throws {
        guard let subcommand = arguments.first else {
            throw BridgeError(code: .invalidArguments, message: usageText())
        }
        if subcommand == "-h" || subcommand == "--help" || subcommand == "help" {
            writeStdout(usageText() + "\n")
            return
        }

        var dataDir: String?
        var spacesBin: String = defaultSpacesBinaryPath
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
                spacesBin = try nextValue(arg)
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
                allowFields = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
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

        guard let dataDir else {
            throw BridgeError(code: .invalidArguments, message: "必须显式提供隔离数据目录 --data <dir>")
        }

        let observedAt = ReaderService.makeObservedAt(overrideClock: clockOverride)
        let client = try SpacesMCPClient(binaryPath: spacesBin, dataDirectory: dataDir)
        defer {
            if let auditLogPath {
                try? writeAuditLog(client.auditLog, to: auditLogPath)
            }
            client.close()
        }

        try client.handshake()

        switch subcommand {
        case "categories":
            let result = try ReaderService.listCategories(
                client: client,
                allowedPairs: allows,
                observedAt: observedAt
            )
            let output = try renderCategories(result, format: format)
            if let outPath {
                try writeAtomically(output, to: outPath)
            }
            writeStdout(output)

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
            let output = try renderPreview(result, format: format)
            if let outPath {
                try writeAtomically(output, to: outPath)
            }
            writeStdout(output)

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
            let output = try renderLookup(result, format: format)
            if let outPath {
                try writeAtomically(output, to: outPath)
            }
            writeStdout(output)

        default:
            throw BridgeError(code: .invalidArguments, message: "未知子命令：\(subcommand)\n\n" + usageText())
        }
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
        lines.append("【分类只读预览】\(result.spaceName) / \(result.categoryName)（非事务快照，已通过 \(result.verificationRounds) 轮完整复扫一致校验）")
        lines.append("总数：\(result.total) | 页长：\(result.pageSize) | 分页数：\(result.pagesFetched) | 观测时刻：\(result.observedAt)")
        lines.append("内容指纹：\(result.contentFingerprint)")
        lines.append("许可填写项：\(result.permittedFields.joined(separator: ", "))")
        lines.append("")
        if result.entities.isEmpty {
            lines.append("（该分类当前无条目）")
        } else {
            for (idx, e) in result.entities.enumerated() {
                lines.append("[\(idx + 1)] 标题：\(e.title) | ID：\(e.id) | 状态：\(e.status) (\(e.phase))")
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

    private static func writeAtomically(_ content: String, to path: String) throws {
        let dest = URL(fileURLWithPath: path)
        let parent = dest.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let tmp = parent.appendingPathComponent(".pa-bridge-tmp-\(UUID().uuidString)")
        try Data(content.utf8).write(to: tmp, options: .atomic)
        if FileManager.default.fileExists(atPath: dest.path) {
            _ = try FileManager.default.replaceItemAt(dest, withItemAt: tmp)
        } else {
            try FileManager.default.moveItem(at: tmp, to: dest)
        }
    }

    private static func writeAuditLog(_ entries: [AuditEntry], to path: String) throws {
        let dest = URL(fileURLWithPath: path)
        let parent = dest.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        var lines: [String] = []
        for entry in entries {
            let data = try JSONSerialization.data(withJSONObject: entry.toJSONObject(), options: [.sortedKeys])
            lines.append(String(decoding: data, as: UTF8.self))
        }
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: dest, options: .atomic)
    }

    private static func writeStdout(_ s: String) {
        FileHandle.standardOutput.write(Data(s.utf8))
    }

    private static func writeStderr(_ s: String) {
        FileHandle.standardError.write(Data(s.utf8))
    }

    private static func usageText() -> String {
        """
        pa-bridge — Mac 只读 Persona Spaces 读桥（仅限显式隔离数据源）

        用法：
          pa-bridge categories --data <dir> --allow <space>:<category> [--allow ...] [--format text|json]
          pa-bridge preview    --data <dir> --space <space> --category <category> --allow <space>:<category> [--page-size <n>] [--page <n>] [--allow-fields <k1,k2>] [--out <file>] [--format text|json]
          pa-bridge lookup     --data <dir> --space <space> --category <category> --id <entity_id> --allow <space>:<category> [--allow-fields <k1,k2>] [--out <file>] [--format text|json]

        可选参数：
          --spaces-bin <path>   指定 Spaces 二进制路径（默认本机 0.8.0 安装包）
          --audit-log <path>    输出只读 MCP 调用审计日志（JSONL）
          --clock <iso8601>     指定固定观测时刻（用于可复现测试）
        """
    }
}

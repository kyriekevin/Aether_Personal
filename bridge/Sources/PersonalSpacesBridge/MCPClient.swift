import Foundation

public struct MCPServerInfo: Sendable {
    public let name: String
    public let version: String
    public let protocolVersion: String
}

public struct MCPToolCallResult: Sendable {
    public let isError: Bool
    public let textContent: String
    public let structuredContent: JSONValue?
}

private final class StderrBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private let maxBytes = 64 * 1024

    func append(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        if data.count < maxBytes {
            let remaining = maxBytes - data.count
            data.append(chunk.prefix(remaining))
        }
    }

    func snapshotString() -> String {
        lock.lock()
        defer { lock.unlock() }
        return String(decoding: data, as: UTF8.self)
    }
}

/// Strictly read-only MCP stdio client for an isolated Spaces binary.
/// Never reads spaces.json directly and structurally enforces an allowlist of {"schema", "query"}.
public final class SpacesMCPClient {
    public static let readOnlyAllowedTools: Set<String> = ["schema", "query"]
    public static let requiredQueryParameters: Set<String> = ["space", "type", "id", "limit", "offset", "sort"]
    public static let supportedVersionPrefix = "0.8."

    private let process: Process
    private let stdinHandle: FileHandle
    private let stdoutHandle: FileHandle
    private let stderrHandle: FileHandle
    private let stderrBuffer = StderrBuffer()
    private let tempHomeDir: URL
    private var readBuffer = Data()
    private var nextId: Int = 1
    private var isClosed = false

    public private(set) var serverInfo: MCPServerInfo?
    public private(set) var availableTools: Set<String> = []
    public private(set) var auditLog: [AuditEntry] = []
    public let sourceInstanceId: String

    /// Returns the real OS user home directory via `getpwuid(getuid())`, independent of `$HOME`.
    public static func realUserHomeDirectory() -> String {
        if let pw = getpwuid(getuid()), let homeCStr = pw.pointee.pw_dir {
            let path = String(cString: homeCStr)
            if !path.isEmpty {
                return path
            }
        }
        return NSHomeDirectory()
    }

    private static func checkNotForbiddenPersonaPath(_ path: String) throws {
        let realHome = URL(fileURLWithPath: realUserHomeDirectory()).resolvingSymlinksInPath().path
        let envHome = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path
        var forbiddenPrefixes: [String] = []
        for home in Set([realHome, envHome]) where !home.isEmpty && home != "/" {
            forbiddenPrefixes.append(contentsOf: [
                home + "/.persona",
                home + "/.persona/extensions/data",
                home + "/.persona/tracks",
                home + "/.persona/data"
            ])
        }
        for prefix in forbiddenPrefixes {
            if path == prefix || path.hasPrefix(prefix + "/") {
                throw BridgeError(
                    code: .invalidArguments,
                    message: "拒绝读取真实 Persona 数据或 tracks 目录；只允许显式隔离的数据目录",
                    detail: "forbidden_persona_path"
                )
            }
        }
        if path.contains("/.persona/") || path.hasSuffix("/.persona") {
            throw BridgeError(
                code: .invalidArguments,
                message: "拒绝读取真实 Persona 数据或 tracks 目录；只允许显式隔离的数据目录",
                detail: "forbidden_persona_path"
            )
        }
    }

    private static func validatePathAndSymlinkChain(_ rawPath: String) throws {
        let standardized = URL(fileURLWithPath: rawPath).standardizedFileURL
        try checkNotForbiddenPersonaPath(standardized.path)
        try checkNotForbiddenPersonaPath(standardized.resolvingSymlinksInPath().path)

        // Walk explicit symlink hops so even broken/multi-hop symlinks targeting /.persona/ are blocked
        var currentPath = standardized.path
        var hops = 0
        while hops < 32 {
            var st = stat()
            guard lstat(currentPath, &st) == 0, (st.st_mode & S_IFMT) == S_IFLNK else {
                break
            }
            guard let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: currentPath) else {
                break
            }
            let nextURL: URL
            if dest.hasPrefix("/") {
                nextURL = URL(fileURLWithPath: dest).standardizedFileURL
            } else {
                nextURL = URL(fileURLWithPath: currentPath)
                    .deletingLastPathComponent()
                    .appendingPathComponent(dest)
                    .standardizedFileURL
            }
            try checkNotForbiddenPersonaPath(nextURL.path)
            try checkNotForbiddenPersonaPath(nextURL.resolvingSymlinksInPath().path)
            currentPath = nextURL.path
            hops += 1
        }
    }

    public static func validateIsolatedDataDirectory(_ rawPath: String) throws -> URL {
        guard !rawPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BridgeError(code: .invalidArguments, message: "必须显式提供隔离数据目录 --data <dir>")
        }
        let expanded = (rawPath as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded).standardizedFileURL

        // Validate the --data directory itself and any symlinks leading to it
        try validatePathAndSymlinkChain(url.path)

        // Also validate <data>/spaces.json if it exists or is a symlink (including dangling symlinks)
        let resolvedDirURL = url.resolvingSymlinksInPath()
        let spacesFilePath = resolvedDirURL.appendingPathComponent("spaces.json").path
        var st = stat()
        if lstat(spacesFilePath, &st) == 0 {
            try validatePathAndSymlinkChain(spacesFilePath)
        }

        return url
    }

    public init(binaryPath: String, dataDirectory: String) throws {
        let dataURL = try Self.validateIsolatedDataDirectory(dataDirectory)

        guard FileManager.default.isExecutableFile(atPath: binaryPath) else {
            throw BridgeError(
                code: .backendError,
                message: "找不到可执行的 Spaces 程序",
                detail: Self.redactPaths(binaryPath)
            )
        }

        // Always create a clean isolated HOME for the child Spaces process
        let isolatedHome = FileManager.default.temporaryDirectory
            .appendingPathComponent("pa-bridge-home-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: isolatedHome, withIntermediateDirectories: true)
        self.tempHomeDir = isolatedHome

        // Compute an opaque source instance identifier (never leaks real user home)
        self.sourceInstanceId = "isolated-" + String(sha256Hex(dataURL.resolvingSymlinksInPath().path).prefix(12))

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binaryPath)
        proc.arguments = ["mcp", "--data", dataURL.path]
        proc.currentDirectoryURL = isolatedHome
        proc.environment = [
            "HOME": isolatedHome.path,
            "TMPDIR": isolatedHome.path,
            "PATH": "/usr/bin:/bin",
            "PERSONA_SPACES_DATA": dataURL.path
        ]

        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        self.process = proc
        self.stdinHandle = inPipe.fileHandleForWriting
        self.stdoutHandle = outPipe.fileHandleForReading
        self.stderrHandle = errPipe.fileHandleForReading

        // Drain stderr asynchronously so child stderr output can never block the pipe buffer
        let buffer = self.stderrBuffer
        self.stderrHandle.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
            } else {
                buffer.append(chunk)
            }
        }

        do {
            try proc.run()
        } catch {
            self.stderrHandle.readabilityHandler = nil
            try? FileManager.default.removeItem(at: isolatedHome)
            throw BridgeError(
                code: .backendError,
                message: "无法启动 Spaces 只读进程",
                detail: Self.redactPaths(error.localizedDescription)
            )
        }
    }

    public func close() {
        guard !isClosed else { return }
        isClosed = true
        stderrHandle.readabilityHandler = nil
        try? stdinHandle.close()
        if process.isRunning {
            process.terminate()
        }
        process.waitUntilExit()
        try? stdoutHandle.close()
        try? stderrHandle.close()
        try? FileManager.default.removeItem(at: tempHomeDir)
    }

    deinit {
        close()
    }

    public func handshake() throws {
        // 1. initialize
        let initResp = try sendRequest(
            method: "initialize",
            params: [
                "protocolVersion": .string("2024-11-05"),
                "capabilities": .object([:]),
                "clientInfo": .object([
                    "name": .string("personal-spaces-bridge"),
                    "version": .string("0.1.0")
                ])
            ],
            toolName: nil
        )

        guard let resultObj = initResp["result"]?.objectValue else {
            throw BridgeError(
                code: .backendError,
                message: "Spaces MCP 握手失败：缺少 initialize 结果"
            )
        }

        let proto = resultObj["protocolVersion"]?.stringValue ?? ""
        let infoObj = resultObj["serverInfo"]?.objectValue ?? [:]
        let serverName = infoObj["name"]?.stringValue ?? ""
        let serverVersion = infoObj["version"]?.stringValue ?? ""

        // Version & server compatibility check: strictly require verified 0.8.x Spaces server
        if serverName != "spaces" {
            throw BridgeError(
                code: .incompatibleVersion,
                message: "不兼容的 MCP 服务：期望 spaces，实际为 \(serverName.isEmpty ? "未知" : serverName)"
            )
        }
        if serverVersion.isEmpty || !serverVersion.hasPrefix(Self.supportedVersionPrefix) {
            throw BridgeError(
                code: .incompatibleVersion,
                message: "不兼容的 Spaces 版本：\(serverVersion.isEmpty ? "（未提供版本号）" : serverVersion)（本读桥仅兼容已验证的 0.8.x 版本）"
            )
        }

        self.serverInfo = MCPServerInfo(name: serverName, version: serverVersion, protocolVersion: proto)

        // 2. notifications/initialized
        try sendNotification(method: "notifications/initialized", params: nil)

        // 3. tools/list
        let listResp = try sendRequest(method: "tools/list", params: [:], toolName: nil)
        guard let listResult = listResp["result"]?.objectValue,
              let toolsArray = listResult["tools"]?.arrayValue else {
            throw BridgeError(
                code: .schemaUnavailable,
                message: "无法获取工具列表（tools/list 缺失），拒绝兜底读取原始 JSON"
            )
        }

        var discovered: Set<String> = []
        var readOnlyStatus: [String: Bool] = [:]
        var queryParamKeys: Set<String> = []
        for item in toolsArray {
            if let obj = item.objectValue, let name = obj["name"]?.stringValue {
                discovered.insert(name)
                if let ann = obj["annotations"]?.objectValue,
                   let ro = ann["readOnlyHint"]?.boolValue {
                    readOnlyStatus[name] = ro
                }
                if name == "query",
                   let inputSchema = obj["inputSchema"]?.objectValue,
                   let props = inputSchema["properties"]?.objectValue {
                    queryParamKeys = Set(props.keys)
                }
            }
        }
        self.availableTools = discovered

        guard discovered.contains("schema") else {
            throw BridgeError(
                code: .schemaUnavailable,
                message: "Spaces MCP 缺少 schema 能力或权限，已中止且绝不兜底读取原始 JSON 文件"
            )
        }
        guard discovered.contains("query") else {
            throw BridgeError(
                code: .schemaUnavailable,
                message: "Spaces MCP 缺少 query 能力或权限，已中止且绝不兜底读取原始 JSON 文件"
            )
        }
        if readOnlyStatus["schema"] == false || readOnlyStatus["query"] == false {
            throw BridgeError(
                code: .incompatibleVersion,
                message: "Spaces MCP 的 schema/query 工具未声明只读属性，拒绝继续"
            )
        }
        let missingQueryParams = Self.requiredQueryParameters.subtracting(queryParamKeys).sorted()
        if !missingQueryParams.isEmpty {
            throw BridgeError(
                code: .incompatibleVersion,
                message: "Spaces MCP 的 query 工具缺少必需的分页/排序/回查参数（\(missingQueryParams.joined(separator: ", "))），不兼容当前读桥"
            )
        }
    }

    public func callReadOnlyTool(name: String, arguments: [String: JSONValue]) throws -> MCPToolCallResult {
        // Hard-coded structural guard: ONLY schema and query are ever permitted
        guard Self.readOnlyAllowedTools.contains(name) else {
            throw BridgeError(
                code: .accessDenied,
                message: "只读读桥禁止调用非只读工具：\(name)"
            )
        }
        guard availableTools.contains(name) else {
            throw BridgeError(
                code: .schemaUnavailable,
                message: "服务端未提供所需只读工具：\(name)，绝不兜底读取原始 JSON"
            )
        }

        let resp = try sendRequest(
            method: "tools/call",
            params: [
                "name": .string(name),
                "arguments": .object(arguments)
            ],
            toolName: name,
            toolArgs: arguments
        )

        if let rpcErr = resp["error"]?.objectValue {
            let msg = rpcErr["message"]?.stringValue ?? "MCP RPC error"
            throw classifyToolError(toolName: name, text: msg)
        }

        guard let result = resp["result"]?.objectValue else {
            throw BridgeError(code: .backendError, message: "Spaces MCP 返回格式无效（缺少 result）")
        }

        let isError = result["isError"]?.boolValue ?? false
        var textParts: [String] = []
        if let contentArr = result["content"]?.arrayValue {
            for item in contentArr {
                if let t = item.objectValue?["text"]?.stringValue {
                    textParts.append(t)
                }
            }
        }
        let text = textParts.joined(separator: "\n")

        var structured = result["structuredContent"]
        if structured == nil && !isError && !text.isEmpty {
            if let data = text.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) {
                structured = JSONValue.from(any: obj)
            }
        }

        if isError {
            // Update last audit entry to reflect error
            if let last = auditLog.popLast() {
                auditLog.append(AuditEntry(
                    sequence: last.sequence,
                    method: last.method,
                    toolName: last.toolName,
                    arguments: last.arguments,
                    isError: true
                ))
            }
            throw classifyToolError(toolName: name, text: text)
        }

        return MCPToolCallResult(isError: false, textContent: text, structuredContent: structured)
    }

    private func classifyToolError(toolName: String, text: String) -> BridgeError {
        let lower = text.lowercased()

        // 1. Incompatible format / version
        if text.contains("只能读取格式") || text.contains("的格式是")
            || lower.contains("unsupported format") || lower.contains("incompatible version") {
            return BridgeError(
                code: .incompatibleVersion,
                message: "不兼容的空间数据版本或格式（未覆盖或兜底读取）",
                detail: Self.redactPaths(text)
            )
        }

        // 2. Schema unavailable / permission denied on schema capability
        let hasPermissionDenial = lower.contains("denied")
            || lower.contains("forbidden")
            || lower.contains("unauthorized")
            || lower.contains("permission")
        if toolName == "schema" && (
            lower.contains("schema unavailable")
            || lower.contains("schema disabled")
            || lower.contains("missing schema")
            || (lower.contains("schema") && hasPermissionDenial)
            || text.contains("缺少 schema")
        ) {
            return BridgeError(
                code: .schemaUnavailable,
                message: "缺少 schema 权限或能力，已中止且绝不兜底读取原始 JSON 文件",
                detail: Self.redactPaths(text)
            )
        }

        // 3. Permission / access denied
        if lower.contains("permission denied")
            || lower.contains("access denied")
            || lower.contains("operation not permitted")
            || lower.contains("unauthorized")
            || lower.contains("forbidden")
            || text.contains("拒绝访问")
            || text.contains("无权限") {
            return BridgeError(
                code: .accessDenied,
                message: "拒绝访问数据源（无读取权限，未兜底读取原始文件）",
                detail: Self.redactPaths(text)
            )
        }

        // 4. Not found (checked before invalidSchema to avoid misclassifying entity titles)
        if text.contains("没有记录")
            || text.contains("没有空间")
            || text.contains("没有类型")
            || lower.contains("not found") {
            return BridgeError(
                code: .notFound,
                message: "未找到指定的空间、分类或条目",
                detail: Self.redactPaths(text)
            )
        }

        // 5. Invalid schema (e.g. 1-phase flow rejected by Spaces)
        let isFlowPhaseValidationError = text.contains("阶段") && (
            text.contains("流程")
            || text.contains("状态")
            || text.contains("2")
            || text.contains("8")
            || lower.contains("flow")
            || lower.contains("phase")
        )
        if text.contains("没有通过检查")
            || text.contains("流程需要")
            || isFlowPhaseValidationError
            || lower.contains("invalid schema")
            || lower.contains("validation failed") {
            return BridgeError(
                code: .invalidSchema,
                message: "空间结构校验失败（例如流程少于 2 个阶段，已被 Spaces 拒绝读取）",
                detail: Self.redactPaths(text)
            )
        }

        return BridgeError(
            code: .backendError,
            message: "Spaces MCP 调用失败",
            detail: Self.redactPaths(text)
        )
    }

    public static func redactPaths(_ text: String) -> String {
        // Strip both real OS home directory and isolated $HOME (raw and symlink-resolved)
        var candidates: Set<String> = []
        let rawHomes = [
            realUserHomeDirectory(),
            NSHomeDirectory(),
            ProcessInfo.processInfo.environment["HOME"] ?? ""
        ]
        for home in rawHomes where !home.isEmpty && home != "/" {
            let trimmed = home.hasSuffix("/") ? String(home.dropLast()) : home
            candidates.insert(trimmed)
            let resolved = URL(fileURLWithPath: trimmed).resolvingSymlinksInPath().path
            if !resolved.isEmpty && resolved != "/" {
                candidates.insert(resolved)
            }
        }
        var output = text
        for path in candidates.sorted(by: { $0.count > $1.count }) {
            output = output.replacingOccurrences(of: path, with: "<HOME>")
        }
        return output
    }

    private func sendNotification(method: String, params: [String: JSONValue]?) throws {
        var msg: [String: JSONValue] = [
            "jsonrpc": .string("2.0"),
            "method": .string(method)
        ]
        if let params {
            msg["params"] = .object(params)
        }
        let line = JSONValue.object(msg).canonicalJSONString() + "\n"
        try writeLine(line)
        auditLog.append(AuditEntry(
            sequence: auditLog.count + 1,
            method: method,
            toolName: nil,
            arguments: nil,
            isError: false
        ))
    }

    private func sendRequest(
        method: String,
        params: [String: JSONValue],
        toolName: String?,
        toolArgs: [String: JSONValue]? = nil
    ) throws -> [String: JSONValue] {
        let reqId = nextId
        nextId += 1

        let msg: [String: JSONValue] = [
            "jsonrpc": .string("2.0"),
            "id": .int(Int64(reqId)),
            "method": .string(method),
            "params": .object(params)
        ]
        let line = JSONValue.object(msg).canonicalJSONString() + "\n"
        try writeLine(line)
        auditLog.append(AuditEntry(
            sequence: auditLog.count + 1,
            method: method,
            toolName: toolName,
            arguments: toolArgs,
            isError: false
        ))

        while true {
            guard let responseLine = readLine() else {
                let errText = stderrBuffer.snapshotString()
                throw BridgeError(
                    code: .backendError,
                    message: "Spaces MCP 进程意外关闭，未返回响应",
                    detail: errText.isEmpty ? nil : Self.redactPaths(errText)
                )
            }
            let trimmed = responseLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            guard let data = trimmed.data(using: .utf8),
                  let rawObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }
            let parsed = JSONValue.from(any: rawObj)
            guard let dict = parsed.objectValue else { continue }
            if let respId = dict["id"]?.intValue, respId == reqId {
                return dict
            }
            // Ignore server notifications while waiting for our request ID
        }
    }

    private func writeLine(_ line: String) throws {
        let data = Data(line.utf8)
        do {
            try stdinHandle.write(contentsOf: data)
        } catch {
            throw BridgeError(
                code: .backendError,
                message: "向 Spaces MCP 写入请求失败",
                detail: Self.redactPaths(error.localizedDescription)
            )
        }
    }

    private func readLine() -> String? {
        while true {
            if let newlineIdx = readBuffer.firstIndex(of: 0x0A) {
                let lineData = readBuffer[..<newlineIdx]
                readBuffer.removeSubrange(...newlineIdx)
                return String(decoding: lineData, as: UTF8.self)
            }
            let chunk = stdoutHandle.availableData
            if chunk.isEmpty {
                if !readBuffer.isEmpty {
                    let remaining = String(decoding: readBuffer, as: UTF8.self)
                    readBuffer.removeAll()
                    return remaining
                }
                return nil
            }
            readBuffer.append(chunk)
        }
    }
}

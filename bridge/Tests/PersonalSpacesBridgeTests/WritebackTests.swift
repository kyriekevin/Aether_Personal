import Foundation
import CryptoKit
import PersonalSpacesBridge
import XCTest

final class WritebackTests: XCTestCase {
    private static let spacesBinary: String = (try? SpacesMCPClient.resolveDefaultSpacesBinaryPath()) ?? ""

    private struct CLIResult {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    private struct MissingBridgeBinaryError: Error, CustomStringConvertible {
        let path: String
        var description: String { "pa-bridge binary not found at \(path)" }
    }

    private func bridgeBinaryURL() throws -> URL {
        let bundleURL = Bundle(for: type(of: self)).bundleURL
        let buildDir = bundleURL.deletingLastPathComponent()
        let direct = buildDir.appendingPathComponent("pa-bridge")
        if FileManager.default.isExecutableFile(atPath: direct.path) {
            return direct
        }
        XCTFail("pa-bridge binary not found at \(direct.path); run `swift build` before `swift test`")
        throw MissingBridgeBinaryError(path: direct.path)
    }

    private func runBridge(
        args: [String],
        isolatedHome: URL,
        timeout: TimeInterval = 20
    ) throws -> CLIResult {
        let process = Process()
        process.executableURL = try bridgeBinaryURL()
        process.arguments = args
        process.environment = [
            "HOME": isolatedHome.path,
            "TMPDIR": isolatedHome.path,
            "PATH": "/usr/bin:/bin",
            "PERSONA_SPACES_DATA": isolatedHome.path
        ]
        process.currentDirectoryURL = isolatedHome

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        try process.run()
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            usleep(10_000)
        }
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
            XCTFail("pa-bridge timed out after \(timeout)s: \(args.joined(separator: " "))")
        }
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        return CLIResult(
            exitCode: process.terminationStatus,
            stdout: String(decoding: outData, as: UTF8.self),
            stderr: String(decoding: errData, as: UTF8.self)
        )
    }

    private func makeTempDir(prefix: String = "pa27-test") throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }

    private func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func writeJSON(_ object: Any, to url: URL) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        try data.write(to: url)
        return sha256Hex(data)
    }

    private func jsonObject(_ text: String) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    private func makeExecutableScript(in dir: URL, name: String, body: String) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try Data(body.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    private func standardFixture() -> [String: Any] {
        let fixtureURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("scripts/writeback_fixture.json")
        guard let data = try? Data(contentsOf: fixtureURL),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            XCTFail("failed to load shared writeback fixture at \(fixtureURL.path)")
            return [:]
        }
        return obj
    }

    private func makeStandardFixture(root: URL) throws -> (dataDir: URL, file: URL, hash: String) {
        let dataDir = root.appendingPathComponent("data", isDirectory: true)
        try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        let file = dataDir.appendingPathComponent("spaces.json")
        let hash = try writeJSON(standardFixture(), to: file)
        return (dataDir, file, hash)
    }

    private func writePreviewArgs(
        dataDir: URL,
        outFile: URL? = nil,
        auditLog: URL? = nil,
        field: String = "note",
        value: String = "周六地铁前午饭（已核对）",
        extra: [String] = []
    ) -> [String] {
        var args = [
            "write-preview",
            "--data", dataDir.path,
            "--spaces-bin", Self.spacesBinary,
            "--space", "s1",
            "--category", "expense",
            "--id", "e2",
            "--allow", "s1:expense",
            "--field", field,
            "--value", value,
            "--clock", "2026-12-26T04:34:00Z",
            "--format", "json"
        ]
        if let outFile { args += ["--out", outFile.path] }
        if let auditLog { args += ["--audit-log", auditLog.path] }
        args += extra
        return args
    }


    private func jsonStringLiteral(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    private func makeWritebackStub(
        root: URL,
        stateFile: URL,
        requestsLog: URL,
        mode: String
    ) throws -> URL {
        let script = """
        #!/usr/bin/python3
        import json, os, sys, time

        state_path = \(jsonStringLiteral(stateFile.path))
        requests_log = \(jsonStringLiteral(requestsLog.path))
        mode = \(jsonStringLiteral(mode))

        def append_req(msg):
            with open(requests_log, "a", encoding="utf-8") as f:
                f.write(json.dumps(msg, ensure_ascii=False) + "\\n")

        def load_state():
            with open(state_path, "r", encoding="utf-8") as f:
                return json.load(f)

        def save_state(st):
            with open(state_path, "w", encoding="utf-8") as f:
                f.write(json.dumps(st, ensure_ascii=False))

        def schema_obj():
            return {
                "id": "s1",
                "name": "合成账本",
                "types": [{
                    "key": "expense",
                    "name": "支出",
                    "flow": [{"name": "待核", "phase": "todo"}, {"name": "已核", "phase": "done"}],
                    "props": [
                        {"key": "amount", "name": "金额", "kind": "number"},
                        {"key": "note", "name": "备注", "kind": "text"}
                    ],
                    "count": 2,
                    "values_schema": {
                        "additionalProperties": False,
                        "properties": {
                            "amount": {"anyOf": [{"title": "金额", "type": "number"}, {"type": "null"}]},
                            "note": {"anyOf": [{"maxLength": 2000, "title": "备注", "type": "string"}, {"type": "null"}]}
                        },
                        "type": "object"
                    }
                }]
            }

        for line in sys.stdin:
            line = line.strip()
            if not line:
                continue
            msg = json.loads(line)
            append_req(msg)
            if "id" not in msg:
                continue
            mid = msg["id"]
            method = msg["method"]
            if method == "initialize":
                res = {"protocolVersion": "2025-06-18", "capabilities": {"tools": {}}, "serverInfo": {"name": "spaces", "version": "0.8.0"}}
            elif method == "tools/list":
                res = {"tools": [
                    {"name": "schema", "annotations": {"readOnlyHint": True}, "inputSchema": {"type": "object", "properties": {"space": {}}}},
                    {"name": "query", "annotations": {"readOnlyHint": True}, "inputSchema": {"type": "object", "properties": {"space": {}, "type": {}, "id": {}, "limit": {}, "offset": {}, "sort": {}}}},
                    {"name": "entity_write", "annotations": {"readOnlyHint": False, "destructiveHint": True}, "inputSchema": {"type": "object", "properties": {"space": {}, "id": {}, "type": {}, "title": {}, "status": {}, "values": {}, "entities": {}}}}
                ]}
            elif method == "tools/call":
                name = msg["params"]["name"]
                args = msg["params"].get("arguments", {})
                if name == "schema":
                    sc = schema_obj()
                    res = {"isError": False, "content": [{"type": "text", "text": json.dumps(sc, ensure_ascii=False)}], "structuredContent": sc}
                elif name == "query":
                    st = load_state()
                    eid = args.get("id")
                    ents = [e for e in st["entities"] if e["id"] == eid] if eid else st["entities"]
                    if not ents:
                        res = {"isError": True, "content": [{"type": "text", "text": "没有记录"}]}
                    else:
                        sc = {"total": len(ents), "groups": [{"key": "", "name": "", "count": len(ents)}], "entities": ents}
                        res = {"isError": False, "content": [{"type": "text", "text": json.dumps(sc, ensure_ascii=False)}], "structuredContent": sc}
                elif name == "entity_write":
                    if mode == "server_error":
                        res = {"isError": True, "content": [{"type": "text", "text": "permission denied (injected server error)"}]}
                    else:
                        if mode in ("break_after_apply", "timeout_after_apply"):
                            st = load_state()
                            eid = args.get("id")
                            vals = args.get("values", {})
                            for e in st["entities"]:
                                if e["id"] == eid:
                                    for k, v in vals.items():
                                        if v is None:
                                            e["values"].pop(k, None)
                                        else:
                                            e["values"][k] = v
                                    e["updated"] = "2026-12-27T00:00:00Z"
                            save_state(st)
                        if mode.startswith("break"):
                            sys.stdout.flush()
                            os._exit(0)
                        if mode.startswith("timeout"):
                            time.sleep(10)
                            os._exit(0)
                        st = load_state()
                        ents = [e for e in st["entities"] if e["id"] == args.get("id")]
                        sc = ents[0] if ents else {}
                        res = {"isError": False, "content": [{"type": "text", "text": json.dumps(sc, ensure_ascii=False)}], "structuredContent": sc}
                else:
                    res = {"isError": True, "content": [{"type": "text", "text": "disallowed"}]}
            else:
                res = {}
            sys.stdout.write(json.dumps({"jsonrpc": "2.0", "id": mid, "result": res}, ensure_ascii=False) + "\\n")
            sys.stdout.flush()
        """
        return try makeExecutableScript(in: root, name: "spaces-write-stub-\(mode)", body: script)
    }

    private func makeStubState() -> [String: Any] {
        [
            "format": 1,
            "entities": [
                [
                    "id": "e2",
                    "type": "expense",
                    "title": "午饭",
                    "status": "已核",
                    "phase": "done",
                    "values": ["amount": 286, "note": "周六地铁前午饭"],
                    "created": "2026-12-26T04:34:00Z",
                    "updated": "2026-12-26T04:34:00Z"
                ],
                [
                    "id": "e3",
                    "type": "expense",
                    "title": "午饭",
                    "status": "已核",
                    "phase": "done",
                    "values": ["amount": 120, "note": "同标题第二笔"],
                    "created": "2026-12-26T04:35:00Z",
                    "updated": "2026-12-26T04:35:00Z"
                ]
            ]
        ]
    }

    private func parseRequestLog(_ url: URL) throws -> [[String: Any]] {
        let text = try String(contentsOf: url, encoding: .utf8)
        return text.split(separator: "\n").compactMap {
            try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
        }
    }

    private func parseAuditLog(_ url: URL) throws -> [[String: Any]] {
        try parseRequestLog(url)
    }

    private func toolCallNames(_ entries: [[String: Any]]) -> [String] {
        entries.compactMap { entry in
            guard (entry["method"] as? String) == "tools/call" else { return nil }
            let params = entry["params"] as? [String: Any]
            return params?["name"] as? String
        }
    }

    // MARK: - Slice 1 (AC1): Preview single-field diff on one synthetic record (read-only, zero writes)

    func testPA27_AC1_writePreview_showsSingleFieldDiffAndPerformsZeroWrites() throws {
        let root = try makeTempDir(prefix: "pa27-s1")
        let homeDir = try makeTempDir(prefix: "pa27-s1-home")
        let (dataDir, fileURL, beforeHash) = try makeStandardFixture(root: root)
        let auditFile = homeDir.appendingPathComponent("audit.jsonl")

        let res = try runBridge(
            args: writePreviewArgs(dataDir: dataDir, auditLog: auditFile),
            isolatedHome: homeDir
        )

        XCTAssertEqual(res.exitCode, 0, "write-preview failed: \(res.stdout) \(res.stderr)")
        let json = try jsonObject(res.stdout)
        XCTAssertEqual(json["mode"] as? String, "single_field_diff_preview")
        XCTAssertEqual(json["status"] as? String, "preview_only")
        XCTAssertEqual(json["space_id"] as? String, "s1")
        XCTAssertEqual(json["category_key"] as? String, "expense")
        XCTAssertEqual(json["entity_id"] as? String, "e2")
        XCTAssertEqual(json["field"] as? String, "note")
        XCTAssertEqual(json["old_value"] as? String, "周六地铁前午饭")
        XCTAssertEqual(json["new_value"] as? String, "周六地铁前午饭（已核对）")
        XCTAssertNotNil(json["preview_digest"] as? String)
        XCTAssertFalse(res.stdout.contains("DO_NOT_LEAK"))
        XCTAssertFalse(res.stdout.contains("无关分类绝密标题"))

        let capability = try XCTUnwrap(json["write_capability"] as? [String: Any])
        XCTAssertEqual(capability["conditional_write_supported"] as? Bool, false)
        XCTAssertEqual(capability["shared_write_supported"] as? Bool, false)
        XCTAssertEqual(capability["requires_exclusive_test_copy"] as? Bool, true)
        XCTAssertEqual(json["write_performed"] as? Bool, false)

        // External proof: fixture bytes unchanged and audit log has zero write tools
        XCTAssertEqual(sha256Hex(try Data(contentsOf: fileURL)), beforeHash)
        let auditText = try String(contentsOf: auditFile, encoding: .utf8)
        XCTAssertFalse(auditText.contains("entity_write"))
        XCTAssertFalse(auditText.contains("delete"))
    }

    // MARK: - Slice 2 (AC1): Cancel proposal performs zero writes and leaves store unchanged

    func testPA27_AC1_writeCancel_performsZeroWritesAndLeavesStoreUnchanged() throws {
        let root = try makeTempDir(prefix: "pa27-s2")
        let homeDir = try makeTempDir(prefix: "pa27-s2-home")
        let (dataDir, fileURL, beforeHash) = try makeStandardFixture(root: root)
        let proposal = homeDir.appendingPathComponent("proposal.json")

        let preview = try runBridge(
            args: writePreviewArgs(dataDir: dataDir, outFile: proposal),
            isolatedHome: homeDir
        )
        XCTAssertEqual(preview.exitCode, 0, "preview failed: \(preview.stdout) \(preview.stderr)")
        let previewJSON = try jsonObject(preview.stdout)
        let digest = try XCTUnwrap(previewJSON["preview_digest"] as? String)

        let cancel = try runBridge(
            args: [
                "write-cancel",
                "--data", dataDir.path,
                "--proposal", proposal.path,
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(cancel.exitCode, 0, "write-cancel failed: \(cancel.stdout) \(cancel.stderr)")
        let cancelJSON = try jsonObject(cancel.stdout)
        XCTAssertEqual(cancelJSON["mode"] as? String, "write_cancel_receipt")
        XCTAssertEqual(cancelJSON["status"] as? String, "canceled")
        XCTAssertEqual(cancelJSON["preview_digest"] as? String, digest)
        XCTAssertEqual(cancelJSON["write_attempted"] as? Bool, false)
        XCTAssertEqual(cancelJSON["write_calls_sent"] as? Int, 0)
        XCTAssertEqual(sha256Hex(try Data(contentsOf: fileURL)), beforeHash)
    }

    // MARK: - Slice 3 (AC1): Explicit confirm changes only target note; independent query matches receipt

    func testPA27_AC1_confirmOnce_changesOnlyTargetNoteOnIndependentReadback() throws {
        let root = try makeTempDir(prefix: "pa27-s3")
        let homeDir = try makeTempDir(prefix: "pa27-s3-home")
        let (dataDir, fileURL, beforeHash) = try makeStandardFixture(root: root)
        let proposal = homeDir.appendingPathComponent("proposal.json")
        let auditFile = homeDir.appendingPathComponent("confirm_audit.jsonl")

        let preview = try runBridge(
            args: writePreviewArgs(dataDir: dataDir, outFile: proposal),
            isolatedHome: homeDir
        )
        XCTAssertEqual(preview.exitCode, 0, "preview failed: \(preview.stdout) \(preview.stderr)")

        let confirm = try runBridge(
            args: [
                "write-confirm",
                "--data", dataDir.path,
                "--spaces-bin", Self.spacesBinary,
                "--proposal", proposal.path,
                "--allow", "s1:expense",
                "--confirm",
                "--exclusive-test-copy",
                "--audit-log", auditFile.path,
                "--clock", "2026-12-26T04:35:00Z",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(confirm.exitCode, 0, "confirm failed: \(confirm.stdout) \(confirm.stderr)")
        let receipt = try jsonObject(confirm.stdout)
        XCTAssertEqual(receipt["mode"] as? String, "single_field_write_receipt")
        XCTAssertEqual(receipt["status"] as? String, "verified")
        XCTAssertEqual(receipt["verified"] as? Bool, true)
        XCTAssertEqual(receipt["write_attempted"] as? Bool, true)
        XCTAssertEqual(receipt["write_calls_sent"] as? Int, 1)
        XCTAssertEqual(receipt["retried"] as? Bool, false)
        XCTAssertEqual(receipt["field"] as? String, "note")

        let readback = try XCTUnwrap(receipt["readback"] as? [String: Any])
        XCTAssertEqual(readback["matches_expected"] as? Bool, true)
        XCTAssertEqual(readback["changed_fields"] as? [String], ["note"])
        let entity = try XCTUnwrap(readback["entity"] as? [String: Any])
        let values = try XCTUnwrap(entity["values"] as? [String: Any])
        XCTAssertEqual(values["note"] as? String, "周六地铁前午饭（已核对）")
        XCTAssertEqual(values["amount"] as? Int, 286)
        XCTAssertEqual(entity["title"] as? String, "午饭")
        XCTAssertEqual(entity["status"] as? String, "已核")

        // Independent query after confirm must match the CLI receipt
        let lookup = try runBridge(
            args: [
                "lookup",
                "--data", dataDir.path,
                "--spaces-bin", Self.spacesBinary,
                "--space", "s1",
                "--category", "expense",
                "--id", "e2",
                "--allow", "s1:expense",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(lookup.exitCode, 0, "lookup failed: \(lookup.stdout) \(lookup.stderr)")
        let lookupJSON = try jsonObject(lookup.stdout)
        let lookupEntity = try XCTUnwrap(lookupJSON["entity"] as? [String: Any])
        let lookupValues = try XCTUnwrap(lookupEntity["values"] as? [String: Any])
        XCTAssertEqual(lookupValues["note"] as? String, "周六地铁前午饭（已核对）")
        XCTAssertEqual(lookupValues["amount"] as? Int, 286)
        XCTAssertEqual(lookupEntity["title"] as? String, "午饭")
        XCTAssertEqual(lookupEntity["status"] as? String, "已核")
        XCTAssertEqual(lookupEntity["created"] as? String, entity["created"] as? String)

        // Sibling entity untouched
        let lookupSibling = try runBridge(
            args: [
                "lookup",
                "--data", dataDir.path,
                "--spaces-bin", Self.spacesBinary,
                "--space", "s1",
                "--category", "expense",
                "--id", "e3",
                "--allow", "s1:expense",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(lookupSibling.exitCode, 0)
        let siblingEntity = try XCTUnwrap((try jsonObject(lookupSibling.stdout))["entity"] as? [String: Any])
        XCTAssertEqual((siblingEntity["values"] as? [String: Any])?["note"] as? String, "同标题第二笔")

        // Store bytes changed (a write really happened)
        XCTAssertNotEqual(sha256Hex(try Data(contentsOf: fileURL)), beforeHash)

        // Audit log: exactly one entity_write with exact narrowed arguments, never delete
        let auditLines = try parseAuditLog(auditFile)
        let writeEntries = auditLines.filter { ($0["tool"] as? String) == "entity_write" }
        XCTAssertEqual(writeEntries.count, 1)
        let writeArgs = try XCTUnwrap(writeEntries.first?["arguments"] as? [String: Any])
        XCTAssertEqual(Set(writeArgs.keys), Set(["space", "id", "values"]))
        XCTAssertEqual(writeArgs["space"] as? String, "s1")
        XCTAssertEqual(writeArgs["id"] as? String, "e2")
        XCTAssertEqual((writeArgs["values"] as? [String: Any])?.keys.map { $0 }, ["note"])
        XCTAssertEqual((writeArgs["values"] as? [String: Any])?["note"] as? String, "周六地铁前午饭（已核对）")
        XCTAssertFalse(auditLines.contains { ($0["tool"] as? String) == "delete" })
    }


    // MARK: - Slice 5 (AC2): Shared target without conditional write stays preview-only; explicit confirmation required

    func testPA27_AC2_sharedTargetWithoutConditionalWriteStaysPreviewOnly() throws {
        let root = try makeTempDir(prefix: "pa27-s5")
        let homeDir = try makeTempDir(prefix: "pa27-s5-home")
        let (dataDir, fileURL, beforeHash) = try makeStandardFixture(root: root)
        let proposal = homeDir.appendingPathComponent("proposal.json")
        let auditFile = homeDir.appendingPathComponent("shared_audit.jsonl")

        let preview = try runBridge(args: writePreviewArgs(dataDir: dataDir, outFile: proposal), isolatedHome: homeDir)
        XCTAssertEqual(preview.exitCode, 0, "preview failed: \(preview.stdout) \(preview.stderr)")
        let previewJSON = try jsonObject(preview.stdout)
        let capability = try XCTUnwrap(previewJSON["write_capability"] as? [String: Any])
        XCTAssertEqual(capability["conditional_write_supported"] as? Bool, false)
        XCTAssertEqual(capability["shared_write_supported"] as? Bool, false)
        XCTAssertEqual(previewJSON["status"] as? String, "preview_only")

        // Confirm WITHOUT --exclusive-test-copy = shared target with unconditional write -> must stay preview-only
        let shared = try runBridge(
            args: [
                "write-confirm",
                "--data", dataDir.path,
                "--spaces-bin", Self.spacesBinary,
                "--proposal", proposal.path,
                "--allow", "s1:expense",
                "--confirm",
                "--audit-log", auditFile.path,
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(shared.exitCode, 23, "Expected exclusive_copy_required (23), got \(shared.exitCode): \(shared.stdout)")
        let sharedJSON = try jsonObject(shared.stdout)
        let sharedErr = try XCTUnwrap(sharedJSON["error"] as? [String: Any])
        XCTAssertEqual(sharedErr["code"] as? String, "exclusive_copy_required")
        XCTAssertEqual(sharedErr["detail"] as? String, "unconditional_write_shared_target_preview_only")
        XCTAssertEqual(sha256Hex(try Data(contentsOf: fileURL)), beforeHash)
        if let data = try? Data(contentsOf: auditFile), let text = String(data: data, encoding: .utf8) {
            XCTAssertFalse(text.contains("entity_write"))
        }

        // Missing explicit --confirm is refused too, zero writes
        let noConfirm = try runBridge(
            args: [
                "write-confirm",
                "--data", dataDir.path,
                "--spaces-bin", Self.spacesBinary,
                "--proposal", proposal.path,
                "--allow", "s1:expense",
                "--exclusive-test-copy",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(noConfirm.exitCode, 20, "Expected confirmation_required (20), got \(noConfirm.exitCode): \(noConfirm.stdout)")
        let noConfirmJSON = try jsonObject(noConfirm.stdout)
        XCTAssertEqual((noConfirmJSON["error"] as? [String: Any])?["code"] as? String, "confirmation_required")
        XCTAssertEqual(sha256Hex(try Data(contentsOf: fileURL)), beforeHash)
    }

    // MARK: - Slice 6 (AC2): Source changed before confirm is refused with zero writes

    func testPA27_AC2_sourceChangedBeforeConfirm_isRefused() throws {
        let root = try makeTempDir(prefix: "pa27-s6")
        let homeDir = try makeTempDir(prefix: "pa27-s6-home")
        let (dataDir, fileURL, _) = try makeStandardFixture(root: root)
        let proposal = homeDir.appendingPathComponent("proposal.json")
        let auditFile = homeDir.appendingPathComponent("changed_audit.jsonl")

        let preview = try runBridge(args: writePreviewArgs(dataDir: dataDir, outFile: proposal), isolatedHome: homeDir)
        XCTAssertEqual(preview.exitCode, 0, "preview failed: \(preview.stdout) \(preview.stderr)")

        // Simulate an external edit to the source copy before confirmation
        var fixture = standardFixture()
        var spaces = try XCTUnwrap(fixture["spaces"] as? [[String: Any]])
        var entities = try XCTUnwrap(spaces[0]["entities"] as? [[String: Any]])
        var e2 = try XCTUnwrap(entities.first { ($0["id"] as? String) == "e2" })
        var values = try XCTUnwrap(e2["values"] as? [String: Any])
        values["note"] = "外部改写"
        e2["values"] = values
        entities[0] = e2
        spaces[0]["entities"] = entities
        fixture["spaces"] = spaces
        let tamperedHash = try writeJSON(fixture, to: fileURL)

        let confirm = try runBridge(
            args: [
                "write-confirm",
                "--data", dataDir.path,
                "--spaces-bin", Self.spacesBinary,
                "--proposal", proposal.path,
                "--allow", "s1:expense",
                "--confirm",
                "--exclusive-test-copy",
                "--audit-log", auditFile.path,
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(confirm.exitCode, 18, "Expected preview_conflict (18), got \(confirm.exitCode): \(confirm.stdout)")
        let confirmJSON = try jsonObject(confirm.stdout)
        let err = try XCTUnwrap(confirmJSON["error"] as? [String: Any])
        XCTAssertEqual(err["code"] as? String, "preview_conflict")
        XCTAssertEqual(err["detail"] as? String, "source_changed_before_confirm")
        XCTAssertEqual(sha256Hex(try Data(contentsOf: fileURL)), tamperedHash)
        let auditText = try String(contentsOf: auditFile, encoding: .utf8)
        XCTAssertFalse(auditText.contains("entity_write"))
    }

    // MARK: - Slice 7 (AC2): Managed field and unknown field are refused before any write

    func testPA27_AC2_managedFieldIsRefused() throws {
        let root = try makeTempDir(prefix: "pa27-s7")
        let homeDir = try makeTempDir(prefix: "pa27-s7-home")
        let dataDir = root.appendingPathComponent("data", isDirectory: true)
        try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        let fixture: [String: Any] = [
            "format": 1,
            "seq": 3,
            "spaces": [[
                "id": "s1",
                "name": "行程合成",
                "types": [[
                    "key": "plan",
                    "name": "日程合成",
                    "props": [
                        ["key": "note", "name": "备注", "kind": "text"],
                        ["key": "booking_calendar", "name": "日历链接（受管）", "kind": "text"],
                        ["key": "booking_link", "name": "日历事件（受管）", "kind": "text"],
                        ["key": "trip_split_group", "name": "分摊组（受管）", "kind": "text"],
                        ["key": "trip_cost_share", "name": "分摊份额（受管）", "kind": "text"]
                    ],
                    "flow": [
                        ["name": "待定", "phase": "todo"],
                        ["name": "完成", "phase": "done"]
                    ]
                ]],
                "entities": [[
                    "id": "p1",
                    "type": "plan",
                    "title": "合成日程",
                    "status": "完成",
                    "values": ["note": "原始备注", "booking_calendar": "cal-1", "booking_link": "evt-1", "trip_split_group": "group-1", "trip_cost_share": "50.00"],
                    "created": "2026-12-26T04:34:00Z",
                    "updated": "2026-12-26T04:34:00Z"
                ]]
            ]]
        ]
        let fileURL = dataDir.appendingPathComponent("spaces.json")
        let beforeHash = try writeJSON(fixture, to: fileURL)

        for managedField in ["booking_calendar", "booking_link", "trip_split_group", "trip_cost_share"] {
            let res = try runBridge(
                args: [
                    "write-preview",
                    "--data", dataDir.path,
                    "--spaces-bin", Self.spacesBinary,
                    "--space", "s1",
                    "--category", "plan",
                    "--id", "p1",
                    "--allow", "s1:plan",
                    "--field", managedField,
                    "--value", "tampered",
                    "--format", "json"
                ],
                isolatedHome: homeDir
            )
            XCTAssertEqual(res.exitCode, 19, "Expected field_not_writable (19) for \(managedField), got \(res.exitCode): \(res.stdout)")
            let json = try jsonObject(res.stdout)
            let err = try XCTUnwrap(json["error"] as? [String: Any])
            XCTAssertEqual(err["code"] as? String, "field_not_writable")
            XCTAssertEqual(err["detail"] as? String, "managed_field")
        }

        // Unknown field refused by schema check
        let unknown = try runBridge(
            args: [
                "write-preview",
                "--data", dataDir.path,
                "--spaces-bin", Self.spacesBinary,
                "--space", "s1",
                "--category", "plan",
                "--id", "p1",
                "--allow", "s1:plan",
                "--field", "not_a_field",
                "--value", "x",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(unknown.exitCode, 19)
        XCTAssertEqual(sha256Hex(try Data(contentsOf: fileURL)), beforeHash)
    }

    // MARK: - Slice 8 (AC2): Missing permission is refused with zero writes

    func testPA27_AC2_missingPermissionIsRefusedWithZeroWrites() throws {
        let root = try makeTempDir(prefix: "pa27-s8")
        let homeDir = try makeTempDir(prefix: "pa27-s8-home")
        let (dataDir, fileURL, beforeHash) = try makeStandardFixture(root: root)
        let proposal = homeDir.appendingPathComponent("proposal.json")

        let preview = try runBridge(args: writePreviewArgs(dataDir: dataDir, outFile: proposal), isolatedHome: homeDir)
        XCTAssertEqual(preview.exitCode, 0, "preview failed: \(preview.stdout) \(preview.stderr)")

        // 8a. Confirm without explicit --allow authorization
        let noAllowAudit = homeDir.appendingPathComponent("no_allow_audit.jsonl")
        let noAllow = try runBridge(
            args: [
                "write-confirm",
                "--data", dataDir.path,
                "--spaces-bin", Self.spacesBinary,
                "--proposal", proposal.path,
                "--confirm",
                "--exclusive-test-copy",
                "--audit-log", noAllowAudit.path,
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(noAllow.exitCode, 12, "Expected access_denied (12), got \(noAllow.exitCode): \(noAllow.stdout)")
        let noAllowJSON = try jsonObject(noAllow.stdout)
        XCTAssertEqual((noAllowJSON["error"] as? [String: Any])?["code"] as? String, "access_denied")
        XCTAssertEqual(sha256Hex(try Data(contentsOf: fileURL)), beforeHash)
        let noAllowAuditText = try String(contentsOf: noAllowAudit, encoding: .utf8)
        XCTAssertFalse(noAllowAuditText.contains("entity_write"))

        // 8b. OS permission denied on the fixture copy at confirm time
        let deniedAudit = homeDir.appendingPathComponent("denied_audit.jsonl")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: fileURL.path)
        let denied = try runBridge(
            args: [
                "write-confirm",
                "--data", dataDir.path,
                "--spaces-bin", Self.spacesBinary,
                "--proposal", proposal.path,
                "--allow", "s1:expense",
                "--confirm",
                "--exclusive-test-copy",
                "--audit-log", deniedAudit.path,
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        XCTAssertEqual(denied.exitCode, 12, "Expected access_denied (12), got \(denied.exitCode): \(denied.stdout)")
        let deniedJSON = try jsonObject(denied.stdout)
        XCTAssertEqual((deniedJSON["error"] as? [String: Any])?["code"] as? String, "access_denied")
        XCTAssertEqual(sha256Hex(try Data(contentsOf: fileURL)), beforeHash)
        let deniedAuditText = try String(contentsOf: deniedAudit, encoding: .utf8)
        XCTAssertFalse(deniedAuditText.contains("entity_write"))
    }


    // MARK: - Slice 9 (AC3): Stream break after execute, consistent readback => verified, zero blind retry

    func testPA27_AC3_streamBreakAfterExecute_readbackConsistentShowsVerified() throws {
        let root = try makeTempDir(prefix: "pa27-s9")
        let homeDir = try makeTempDir(prefix: "pa27-s9-home")
        let dataDir = root.appendingPathComponent("data", isDirectory: true)
        try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        let stateFile = dataDir.appendingPathComponent("spaces.json")
        _ = try writeJSON(makeStubState(), to: stateFile)
        let requestsLog = root.appendingPathComponent("requests.jsonl")
        let stub = try makeWritebackStub(root: root, stateFile: stateFile, requestsLog: requestsLog, mode: "break_after_apply")
        let proposal = homeDir.appendingPathComponent("proposal.json")
        let auditFile = homeDir.appendingPathComponent("confirm_audit.jsonl")

        let preview = try runBridge(
            args: [
                "write-preview",
                "--data", dataDir.path,
                "--spaces-bin", stub.path,
                "--space", "s1",
                "--category", "expense",
                "--id", "e2",
                "--allow", "s1:expense",
                "--field", "note",
                "--value", "断流后仍应核实",
                "--out", proposal.path,
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(preview.exitCode, 0, "preview failed: \(preview.stdout) \(preview.stderr)")

        let confirm = try runBridge(
            args: [
                "write-confirm",
                "--data", dataDir.path,
                "--spaces-bin", stub.path,
                "--proposal", proposal.path,
                "--allow", "s1:expense",
                "--confirm",
                "--exclusive-test-copy",
                "--write-timeout-ms", "2000",
                "--audit-log", auditFile.path,
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(confirm.exitCode, 0, "confirm failed: \(confirm.stdout) \(confirm.stderr)")
        let receipt = try jsonObject(confirm.stdout)
        XCTAssertEqual(receipt["status"] as? String, "verified")
        XCTAssertEqual(receipt["verified"] as? Bool, true)
        XCTAssertEqual(receipt["write_calls_sent"] as? Int, 1)
        XCTAssertEqual(receipt["retried"] as? Bool, false)
        XCTAssertEqual(receipt["write_transport"] as? String, "connection_closed")
        let readback = try XCTUnwrap(receipt["readback"] as? [String: Any])
        XCTAssertEqual(readback["matches_expected"] as? Bool, true)
        XCTAssertEqual(readback["changed_fields"] as? [String], ["note"])
        let entity = try XCTUnwrap(readback["entity"] as? [String: Any])
        XCTAssertEqual((entity["values"] as? [String: Any])?["note"] as? String, "断流后仍应核实")

        // Independent wire proof: exactly one entity_write outbound across write + readback connections, no delete
        let requests = try parseRequestLog(requestsLog)
        let tools = toolCallNames(requests)
        XCTAssertEqual(tools.filter { $0 == "entity_write" }.count, 1)
        XCTAssertFalse(tools.contains("delete"))
        let auditEntries = try parseAuditLog(auditFile)
        XCTAssertEqual(auditEntries.filter { ($0["tool"] as? String) == "entity_write" }.count, 1)
        XCTAssertFalse(auditEntries.contains { ($0["tool"] as? String) == "delete" })
    }

    // MARK: - Slice 10 (AC3): Stream break after execute, inconsistent readback => unknown, zero blind retry

    func testPA27_AC3_streamBreakAfterExecute_readbackInconsistentShowsUnknownZeroRetry() throws {
        let root = try makeTempDir(prefix: "pa27-s10")
        let homeDir = try makeTempDir(prefix: "pa27-s10-home")
        let dataDir = root.appendingPathComponent("data", isDirectory: true)
        try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        let stateFile = dataDir.appendingPathComponent("spaces.json")
        _ = try writeJSON(makeStubState(), to: stateFile)
        let requestsLog = root.appendingPathComponent("requests.jsonl")
        let stub = try makeWritebackStub(root: root, stateFile: stateFile, requestsLog: requestsLog, mode: "break_no_apply")
        let proposal = homeDir.appendingPathComponent("proposal.json")

        let preview = try runBridge(
            args: [
                "write-preview",
                "--data", dataDir.path,
                "--spaces-bin", stub.path,
                "--space", "s1",
                "--category", "expense",
                "--id", "e2",
                "--allow", "s1:expense",
                "--field", "note",
                "--value", "不应被写入",
                "--out", proposal.path,
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(preview.exitCode, 0, "preview failed: \(preview.stdout) \(preview.stderr)")

        let confirm = try runBridge(
            args: [
                "write-confirm",
                "--data", dataDir.path,
                "--spaces-bin", stub.path,
                "--proposal", proposal.path,
                "--allow", "s1:expense",
                "--confirm",
                "--exclusive-test-copy",
                "--write-timeout-ms", "2000",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(confirm.exitCode, 21, "Expected write_outcome_unknown (21), got \(confirm.exitCode): \(confirm.stdout)")
        let receipt = try jsonObject(confirm.stdout)
        XCTAssertEqual(receipt["status"] as? String, "unknown")
        XCTAssertEqual(receipt["verified"] as? Bool, false)
        XCTAssertEqual(receipt["write_attempted"] as? Bool, true)
        XCTAssertEqual(receipt["write_calls_sent"] as? Int, 1)
        XCTAssertEqual(receipt["retried"] as? Bool, false)
        XCTAssertEqual(receipt["error_code"] as? String, "write_outcome_unknown")
        XCTAssertEqual(receipt["write_transport"] as? String, "connection_closed")
        let readback = try XCTUnwrap(receipt["readback"] as? [String: Any])
        XCTAssertEqual(readback["matches_expected"] as? Bool, false)
        XCTAssertEqual(readback["changed_fields"] as? [String], [])
        let entity = try XCTUnwrap(readback["entity"] as? [String: Any])
        XCTAssertEqual((entity["values"] as? [String: Any])?["note"] as? String, "周六地铁前午饭")

        let requests = try parseRequestLog(requestsLog)
        let tools = toolCallNames(requests)
        XCTAssertEqual(tools.filter { $0 == "entity_write" }.count, 1, "Must never blindly retry entity_write")
        XCTAssertFalse(tools.contains("delete"))
        let state = try jsonObject(String(decoding: try Data(contentsOf: stateFile), as: UTF8.self))
        let stateEntities = try XCTUnwrap(state["entities"] as? [[String: Any]])
        let e2 = try XCTUnwrap(stateEntities.first { ($0["id"] as? String) == "e2" })
        XCTAssertEqual((e2["values"] as? [String: Any])?["note"] as? String, "周六地铁前午饭")
    }

    // MARK: - Slice 11 (AC3): Timeout after execute reads back first; consistent => verified

    func testPA27_AC3_timeoutAfterExecute_readsBackFirstAndVerifies() throws {
        let root = try makeTempDir(prefix: "pa27-s11")
        let homeDir = try makeTempDir(prefix: "pa27-s11-home")
        let dataDir = root.appendingPathComponent("data", isDirectory: true)
        try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        let stateFile = dataDir.appendingPathComponent("spaces.json")
        _ = try writeJSON(makeStubState(), to: stateFile)
        let requestsLog = root.appendingPathComponent("requests.jsonl")
        let stub = try makeWritebackStub(root: root, stateFile: stateFile, requestsLog: requestsLog, mode: "timeout_after_apply")
        let proposal = homeDir.appendingPathComponent("proposal.json")

        let preview = try runBridge(
            args: [
                "write-preview",
                "--data", dataDir.path,
                "--spaces-bin", stub.path,
                "--space", "s1",
                "--category", "expense",
                "--id", "e2",
                "--allow", "s1:expense",
                "--field", "note",
                "--value", "超时后回读核实",
                "--out", proposal.path,
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(preview.exitCode, 0, "preview failed: \(preview.stdout) \(preview.stderr)")

        let confirm = try runBridge(
            args: [
                "write-confirm",
                "--data", dataDir.path,
                "--spaces-bin", stub.path,
                "--proposal", proposal.path,
                "--allow", "s1:expense",
                "--confirm",
                "--exclusive-test-copy",
                "--write-timeout-ms", "300",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(confirm.exitCode, 0, "confirm failed: \(confirm.stdout) \(confirm.stderr)")
        let receipt = try jsonObject(confirm.stdout)
        XCTAssertEqual(receipt["status"] as? String, "verified")
        XCTAssertEqual(receipt["verified"] as? Bool, true)
        XCTAssertEqual(receipt["write_transport"] as? String, "timed_out")
        XCTAssertEqual(receipt["write_calls_sent"] as? Int, 1)
        XCTAssertEqual(receipt["retried"] as? Bool, false)
        let readback = try XCTUnwrap(receipt["readback"] as? [String: Any])
        XCTAssertEqual(readback["matches_expected"] as? Bool, true)
        XCTAssertEqual(readback["changed_fields"] as? [String], ["note"])

        let requests = try parseRequestLog(requestsLog)
        let tools = toolCallNames(requests)
        XCTAssertEqual(tools.filter { $0 == "entity_write" }.count, 1)
        XCTAssertFalse(tools.contains("delete"))
    }


    // MARK: - AC3: Explicit server error on mismatch is surfaced (not unknown), readback attempted, zero retry

    func testPA27_AC3_serverErrorMismatch_surfacesExplicitErrorWithoutBlindRetry() throws {
        let root = try makeTempDir(prefix: "pa27-s11b")
        let homeDir = try makeTempDir(prefix: "pa27-s11b-home")
        let dataDir = root.appendingPathComponent("data", isDirectory: true)
        try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        let stateFile = dataDir.appendingPathComponent("spaces.json")
        _ = try writeJSON(makeStubState(), to: stateFile)
        let requestsLog = root.appendingPathComponent("requests.jsonl")
        let stub = try makeWritebackStub(root: root, stateFile: stateFile, requestsLog: requestsLog, mode: "server_error")
        let proposal = homeDir.appendingPathComponent("proposal.json")
        let auditFile = homeDir.appendingPathComponent("server_error_audit.jsonl")

        let preview = try runBridge(
            args: [
                "write-preview",
                "--data", dataDir.path,
                "--spaces-bin", stub.path,
                "--space", "s1",
                "--category", "expense",
                "--id", "e2",
                "--allow", "s1:expense",
                "--field", "note",
                "--value", "服务端拒绝不得写入",
                "--out", proposal.path,
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(preview.exitCode, 0, "preview failed: \(preview.stdout) \(preview.stderr)")

        let confirm = try runBridge(
            args: [
                "write-confirm",
                "--data", dataDir.path,
                "--spaces-bin", stub.path,
                "--proposal", proposal.path,
                "--allow", "s1:expense",
                "--confirm",
                "--exclusive-test-copy",
                "--write-timeout-ms", "2000",
                "--audit-log", auditFile.path,
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(confirm.exitCode, 12, "Expected explicit access_denied (12), got \(confirm.exitCode): \(confirm.stdout)")
        let errJSON = try jsonObject(confirm.stdout)
        XCTAssertNil(errJSON["status"], "server_error mismatch must surface an error, not an unknown receipt")
        let err = try XCTUnwrap(errJSON["error"] as? [String: Any])
        XCTAssertEqual(err["code"] as? String, "access_denied")
        XCTAssertTrue((err["detail"] as? String ?? "").contains("permission denied"))

        // Fixture unchanged and exactly one write attempt (no blind retry); readback query happened after write.
        let state = try jsonObject(String(decoding: try Data(contentsOf: stateFile), as: UTF8.self))
        let stateEntities = try XCTUnwrap(state["entities"] as? [[String: Any]])
        let e2 = try XCTUnwrap(stateEntities.first { ($0["id"] as? String) == "e2" })
        XCTAssertEqual((e2["values"] as? [String: Any])?["note"] as? String, "周六地铁前午饭")
        let requests = try parseRequestLog(requestsLog)
        let tools = toolCallNames(requests)
        XCTAssertEqual(tools.filter { $0 == "entity_write" }.count, 1, "Must never blindly retry entity_write")
        XCTAssertFalse(tools.contains("delete"))
        let auditEntries = try parseAuditLog(auditFile)
        XCTAssertEqual(auditEntries.filter { ($0["tool"] as? String) == "entity_write" }.count, 1)
        let writeIdx = try XCTUnwrap(auditEntries.firstIndex { ($0["tool"] as? String) == "entity_write" })
        XCTAssertTrue(
            auditEntries[(writeIdx + 1)...].contains { ($0["tool"] as? String) == "query" },
            "Independent readback query must run after explicit server error"
        )
    }

    // MARK: - Slice 12a (AC3): Compensation conflict refuses overwrite, zero write, never delete

    func testPA27_AC3_compensationConflict_refusesOverwriteWithoutDelete() throws {
        let root = try makeTempDir(prefix: "pa27-s12a")
        let homeDir = try makeTempDir(prefix: "pa27-s12a-home")
        let (dataDir, fileURL, _) = try makeStandardFixture(root: root)
        let proposal = homeDir.appendingPathComponent("proposal.json")
        let receipt = homeDir.appendingPathComponent("receipt.json")
        let compAudit = homeDir.appendingPathComponent("comp_audit.jsonl")

        let preview = try runBridge(args: writePreviewArgs(dataDir: dataDir, outFile: proposal), isolatedHome: homeDir)
        XCTAssertEqual(preview.exitCode, 0, "preview failed: \(preview.stdout) \(preview.stderr)")
        let confirm = try runBridge(
            args: [
                "write-confirm",
                "--data", dataDir.path,
                "--spaces-bin", Self.spacesBinary,
                "--proposal", proposal.path,
                "--allow", "s1:expense",
                "--confirm",
                "--exclusive-test-copy",
                "--out", receipt.path,
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(confirm.exitCode, 0, "confirm failed: \(confirm.stdout) \(confirm.stderr)")

        // External conflicting edit to the same target field before compensation
        var fixture = standardFixture()
        var spaces = try XCTUnwrap(fixture["spaces"] as? [[String: Any]])
        var entities = try XCTUnwrap(spaces[0]["entities"] as? [[String: Any]])
        var e2 = try XCTUnwrap(entities.first { ($0["id"] as? String) == "e2" })
        var values = try XCTUnwrap(e2["values"] as? [String: Any])
        values["note"] = "别人刚刚改过"
        e2["values"] = values
        entities[0] = e2
        spaces[0]["entities"] = entities
        fixture["spaces"] = spaces
        let conflictHash = try writeJSON(fixture, to: fileURL)

        let comp = try runBridge(
            args: [
                "write-compensate",
                "--data", dataDir.path,
                "--spaces-bin", Self.spacesBinary,
                "--receipt", receipt.path,
                "--allow", "s1:expense",
                "--audit-log", compAudit.path,
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(comp.exitCode, 22, "Expected compensation_conflict (22), got \(comp.exitCode): \(comp.stdout)")
        let compJSON = try jsonObject(comp.stdout)
        let err = try XCTUnwrap(compJSON["error"] as? [String: Any])
        XCTAssertEqual(err["code"] as? String, "compensation_conflict")
        XCTAssertEqual(sha256Hex(try Data(contentsOf: fileURL)), conflictHash)
        let auditText = try String(contentsOf: compAudit, encoding: .utf8)
        XCTAssertFalse(auditText.contains("entity_write"))
        XCTAssertFalse(auditText.contains("delete"))
    }

    // MARK: - Slice 12b (AC3): Undo is a separate confirmed compensating write; never calls delete

    func testPA27_AC3_compensation_succeedsAsSeparateConfirmedWriteNeverDelete() throws {
        let root = try makeTempDir(prefix: "pa27-s12b")
        let homeDir = try makeTempDir(prefix: "pa27-s12b-home")
        let (dataDir, fileURL, beforeHash) = try makeStandardFixture(root: root)
        let proposal = homeDir.appendingPathComponent("proposal.json")
        let receipt = homeDir.appendingPathComponent("receipt.json")
        let compProposal = homeDir.appendingPathComponent("comp_proposal.json")
        let compAudit = homeDir.appendingPathComponent("comp_confirm_audit.jsonl")

        let preview = try runBridge(args: writePreviewArgs(dataDir: dataDir, outFile: proposal), isolatedHome: homeDir)
        XCTAssertEqual(preview.exitCode, 0, "preview failed: \(preview.stdout) \(preview.stderr)")
        let previewJSON = try jsonObject(preview.stdout)
        let originalDigest = try XCTUnwrap(previewJSON["preview_digest"] as? String)

        let confirm = try runBridge(
            args: [
                "write-confirm",
                "--data", dataDir.path,
                "--spaces-bin", Self.spacesBinary,
                "--proposal", proposal.path,
                "--allow", "s1:expense",
                "--confirm",
                "--exclusive-test-copy",
                "--out", receipt.path,
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(confirm.exitCode, 0, "confirm failed: \(confirm.stdout) \(confirm.stderr)")
        let afterWriteHash = sha256Hex(try Data(contentsOf: fileURL))
        XCTAssertNotEqual(afterWriteHash, beforeHash)

        let comp = try runBridge(
            args: [
                "write-compensate",
                "--data", dataDir.path,
                "--spaces-bin", Self.spacesBinary,
                "--receipt", receipt.path,
                "--allow", "s1:expense",
                "--out", compProposal.path,
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(comp.exitCode, 0, "write-compensate failed: \(comp.stdout) \(comp.stderr)")
        let compJSON = try jsonObject(comp.stdout)
        XCTAssertEqual(compJSON["mode"] as? String, "single_field_diff_preview")
        XCTAssertEqual(compJSON["status"] as? String, "preview_only")
        XCTAssertEqual(compJSON["field"] as? String, "note")
        XCTAssertEqual(compJSON["old_value"] as? String, "周六地铁前午饭（已核对）")
        XCTAssertEqual(compJSON["new_value"] as? String, "周六地铁前午饭")
        XCTAssertEqual(compJSON["compensation_of"] as? String, originalDigest)
        XCTAssertNotEqual(compJSON["preview_digest"] as? String, originalDigest)
        XCTAssertEqual(sha256Hex(try Data(contentsOf: fileURL)), afterWriteHash, "compensate preview must be read-only")

        let compConfirm = try runBridge(
            args: [
                "write-confirm",
                "--data", dataDir.path,
                "--spaces-bin", Self.spacesBinary,
                "--proposal", compProposal.path,
                "--allow", "s1:expense",
                "--confirm",
                "--exclusive-test-copy",
                "--audit-log", compAudit.path,
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(compConfirm.exitCode, 0, "compensating confirm failed: \(compConfirm.stdout) \(compConfirm.stderr)")
        let compReceipt = try jsonObject(compConfirm.stdout)
        XCTAssertEqual(compReceipt["status"] as? String, "verified")
        XCTAssertEqual(compReceipt["write_calls_sent"] as? Int, 1)
        let compReadback = try XCTUnwrap(compReceipt["readback"] as? [String: Any])
        XCTAssertEqual(compReadback["changed_fields"] as? [String], ["note"])
        let compEntity = try XCTUnwrap(compReadback["entity"] as? [String: Any])
        let compValues = try XCTUnwrap(compEntity["values"] as? [String: Any])
        XCTAssertEqual(compValues["note"] as? String, "周六地铁前午饭")
        XCTAssertEqual(compValues["amount"] as? Int, 286)

        // Independent lookup matches compensating readback; sibling untouched
        let lookup = try runBridge(
            args: [
                "lookup",
                "--data", dataDir.path,
                "--spaces-bin", Self.spacesBinary,
                "--space", "s1",
                "--category", "expense",
                "--id", "e2",
                "--allow", "s1:expense",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(lookup.exitCode, 0)
        let lookupEntity = try XCTUnwrap((try jsonObject(lookup.stdout))["entity"] as? [String: Any])
        XCTAssertEqual((lookupEntity["values"] as? [String: Any])?["note"] as? String, "周六地铁前午饭")

        // Audit proves compensating write uses entity_write only, exact single field, never delete
        let auditLines = try parseAuditLog(compAudit)
        let writeEntries = auditLines.filter { ($0["tool"] as? String) == "entity_write" }
        XCTAssertEqual(writeEntries.count, 1)
        let writeArgs = try XCTUnwrap(writeEntries.first?["arguments"] as? [String: Any])
        XCTAssertEqual(Set(writeArgs.keys), Set(["space", "id", "values"]))
        XCTAssertEqual((writeArgs["values"] as? [String: Any])?["note"] as? String, "周六地铁前午饭")
        XCTAssertFalse(auditLines.contains { ($0["tool"] as? String) == "delete" })
    }


    // MARK: - Managed computed/relation fields refused (AC2 extension)

    func testPA27_AC2_rollupAndRelationFieldsAreRefused() throws {
        let root = try makeTempDir(prefix: "pa27-rollup")
        let homeDir = try makeTempDir(prefix: "pa27-rollup-home")
        let dataDir = root.appendingPathComponent("data", isDirectory: true)
        try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        let fixture: [String: Any] = [
            "format": 1,
            "seq": 3,
            "spaces": [[
                "id": "s1",
                "name": "合成行程",
                "types": [
                    [
                        "key": "trip",
                        "name": "旅行",
                        "props": [
                            ["key": "summary", "name": "简介", "kind": "text"],
                            ["key": "stops", "name": "日程数", "kind": "rollup", "via": "plan.trip", "op": "count"]
                        ],
                        "flow": [["name": "想去", "phase": "todo"], ["name": "已去", "phase": "done"]]
                    ],
                    [
                        "key": "plan",
                        "name": "日程",
                        "props": [
                            ["key": "trip", "name": "旅行", "kind": "relation", "target": "trip", "back": "日程"],
                            ["key": "note", "name": "备注", "kind": "text"]
                        ],
                        "flow": [["name": "待定", "phase": "todo"], ["name": "已定", "phase": "done"]]
                    ]
                ],
                "entities": [
                    ["id": "t1", "type": "trip", "title": "合成旅行", "status": "想去", "values": ["summary": "合成"], "created": "2026-12-26T04:34:00Z", "updated": "2026-12-26T04:34:00Z"],
                    ["id": "p1", "type": "plan", "title": "合成日程", "status": "已定", "values": ["trip": ["t1"], "note": "旧"], "created": "2026-12-26T04:34:00Z", "updated": "2026-12-26T04:34:00Z"]
                ]
            ]]
        ]
        let fileURL = dataDir.appendingPathComponent("spaces.json")
        let beforeHash = try writeJSON(fixture, to: fileURL)

        let rollup = try runBridge(
            args: [
                "write-preview",
                "--data", dataDir.path,
                "--spaces-bin", Self.spacesBinary,
                "--space", "s1",
                "--category", "trip",
                "--id", "t1",
                "--allow", "s1:trip",
                "--field", "stops",
                "--value", "99",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(rollup.exitCode, 19, "Expected field_not_writable (19), got \(rollup.exitCode): \(rollup.stdout)")
        let rollupJSON = try jsonObject(rollup.stdout)
        let rollupErr = try XCTUnwrap(rollupJSON["error"] as? [String: Any])
        XCTAssertEqual(rollupErr["code"] as? String, "field_not_writable")
        XCTAssertEqual(rollupErr["detail"] as? String, "managed_field:rollup")

        let relation = try runBridge(
            args: [
                "write-preview",
                "--data", dataDir.path,
                "--spaces-bin", Self.spacesBinary,
                "--space", "s1",
                "--category", "plan",
                "--id", "p1",
                "--allow", "s1:plan",
                "--field", "trip",
                "--value-json", "[\"t1\"]",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(relation.exitCode, 19, "Expected field_not_writable (19), got \(relation.exitCode): \(relation.stdout)")
        let relationJSON = try jsonObject(relation.stdout)
        XCTAssertEqual((relationJSON["error"] as? [String: Any])?["detail"] as? String, "unsupported_field_kind")
        XCTAssertEqual(sha256Hex(try Data(contentsOf: fileURL)), beforeHash)
    }

    // MARK: - Free-exploration counterexample: different synthetic input, special characters, typed number field

    func testPA27_exploration_differentSyntheticInput_cjkEmojiNewlineAndNumberField() throws {
        let root = try makeTempDir(prefix: "pa27-explore")
        let homeDir = try makeTempDir(prefix: "pa27-explore-home")
        let dataDir = root.appendingPathComponent("data", isDirectory: true)
        try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        let fixture: [String: Any] = [
            "format": 1,
            "seq": 21,
            "spaces": [
                [
                    "id": "health1",
                    "name": "健康与饮食",
                    "types": [[
                        "key": "meal_drink",
                        "name": "饮食记录",
                        "props": [
                            ["key": "caffeine_mg", "name": "咖啡因", "kind": "number"],
                            ["key": "note", "name": "备注", "kind": "text"]
                        ],
                        "flow": [
                            ["name": "已确认", "phase": "doing"],
                            ["name": "已归档", "phase": "done"]
                        ]
                    ]],
                    "entities": [
                        [
                            "id": "m10",
                            "type": "meal_drink",
                            "title": "冰美式 \"特浓\"\n加冰 ☕",
                            "status": "已确认",
                            "values": ["caffeine_mg": 120, "note": "原始\n多行\t备注"],
                            "created": "2026-12-26T04:34:00Z",
                            "updated": "2026-12-26T04:34:00Z"
                        ],
                        [
                            "id": "m2",
                            "type": "meal_drink",
                            "title": "冰美式 \"特浓\"\n加冰 ☕",
                            "status": "已归档",
                            "values": ["caffeine_mg": 80],
                            "created": "2026-12-26T04:34:00Z",
                            "updated": "2026-12-26T04:34:00Z"
                        ]
                    ]
                ],
                [
                    "id": "private2",
                    "name": "独立私人空间",
                    "types": [[
                        "key": "private_log",
                        "name": "私密日志",
                        "props": [["key": "body", "name": "内容", "kind": "text"]],
                        "flow": [["name": "草稿", "phase": "todo"], ["name": "完成", "phase": "done"]]
                    ]],
                    "entities": [[
                        "id": "p1",
                        "type": "private_log",
                        "title": "另一个空间的隐私标题",
                        "status": "完成",
                        "values": ["body": "PRIVATE_DO_NOT_TOUCH"],
                        "created": "2026-12-26T05:00:00Z",
                        "updated": "2026-12-26T05:00:00Z"
                    ]]
                ]
            ]
        ]
        let fileURL = dataDir.appendingPathComponent("spaces.json")
        _ = try writeJSON(fixture, to: fileURL)
        let proposal = homeDir.appendingPathComponent("proposal.json")
        let specialNote = "核对：午饭 286 元，含「引号」\n第二行 🍜"

        let preview = try runBridge(
            args: [
                "write-preview",
                "--data", dataDir.path,
                "--spaces-bin", Self.spacesBinary,
                "--space", "health1",
                "--category", "meal_drink",
                "--id", "m10",
                "--allow", "health1:meal_drink",
                "--field", "note",
                "--value", specialNote,
                "--out", proposal.path,
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(preview.exitCode, 0, "preview failed: \(preview.stdout) \(preview.stderr)")
        XCTAssertFalse(preview.stdout.contains("PRIVATE_DO_NOT_TOUCH"))
        XCTAssertFalse(preview.stdout.contains("另一个空间的隐私标题"))

        let confirm = try runBridge(
            args: [
                "write-confirm",
                "--data", dataDir.path,
                "--spaces-bin", Self.spacesBinary,
                "--proposal", proposal.path,
                "--allow", "health1:meal_drink",
                "--confirm",
                "--exclusive-test-copy",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(confirm.exitCode, 0, "confirm failed: \(confirm.stdout) \(confirm.stderr)")
        let receipt = try jsonObject(confirm.stdout)
        XCTAssertEqual(receipt["status"] as? String, "verified")
        let readbackEntity = try XCTUnwrap((receipt["readback"] as? [String: Any])?["entity"] as? [String: Any])
        let readbackValues = try XCTUnwrap(readbackEntity["values"] as? [String: Any])
        XCTAssertEqual(readbackValues["note"] as? String, specialNote)
        XCTAssertEqual(readbackValues["caffeine_mg"] as? Int, 120)

        // Independent lookup of sibling and unrelated space remain intact
        let sibling = try runBridge(
            args: [
                "lookup",
                "--data", dataDir.path,
                "--spaces-bin", Self.spacesBinary,
                "--space", "health1",
                "--category", "meal_drink",
                "--id", "m2",
                "--allow", "health1:meal_drink",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(sibling.exitCode, 0)
        let siblingEntity = try XCTUnwrap((try jsonObject(sibling.stdout))["entity"] as? [String: Any])
        XCTAssertEqual((siblingEntity["values"] as? [String: Any])?["caffeine_mg"] as? Int, 80)
        XCTAssertNil((siblingEntity["values"] as? [String: Any])?["note"])

        // Typed number field update with different value encoding
        let numberProposal = homeDir.appendingPathComponent("number_proposal.json")
        let numberPreview = try runBridge(
            args: [
                "write-preview",
                "--data", dataDir.path,
                "--spaces-bin", Self.spacesBinary,
                "--space", "health1",
                "--category", "meal_drink",
                "--id", "m10",
                "--allow", "health1:meal_drink",
                "--field", "caffeine_mg",
                "--value", "95",
                "--out", numberProposal.path,
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(numberPreview.exitCode, 0, "number preview failed: \(numberPreview.stdout) \(numberPreview.stderr)")
        let numberPreviewJSON = try jsonObject(numberPreview.stdout)
        XCTAssertEqual(numberPreviewJSON["old_value"] as? Int, 120)
        XCTAssertEqual(numberPreviewJSON["new_value"] as? Int, 95)

        let numberConfirm = try runBridge(
            args: [
                "write-confirm",
                "--data", dataDir.path,
                "--spaces-bin", Self.spacesBinary,
                "--proposal", numberProposal.path,
                "--allow", "health1:meal_drink",
                "--confirm",
                "--exclusive-test-copy",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(numberConfirm.exitCode, 0, "number confirm failed: \(numberConfirm.stdout) \(numberConfirm.stderr)")
        let numberReceipt = try jsonObject(numberConfirm.stdout)
        XCTAssertEqual(numberReceipt["status"] as? String, "verified")
        let numberEntity = try XCTUnwrap((numberReceipt["readback"] as? [String: Any])?["entity"] as? [String: Any])
        let numberValues = try XCTUnwrap(numberEntity["values"] as? [String: Any])
        XCTAssertEqual(numberValues["caffeine_mg"] as? Int, 95)
        XCTAssertEqual(numberValues["note"] as? String, specialNote)

        // Unrelated space bytes in file remain untouched
        let finalData = try Data(contentsOf: fileURL)
        let finalText = String(decoding: finalData, as: UTF8.self)
        XCTAssertTrue(finalText.contains("PRIVATE_DO_NOT_TOUCH"))
    }


    // MARK: - Security: write-confirm rejects real user data paths and non-copy targets

    func testPA27_security_writeConfirmRejectsRealPersonaAndHomePaths() throws {
        let homeDir = try makeTempDir(prefix: "pa27-sec-home")
        let dummyProposal = homeDir.appendingPathComponent("dummy-proposal.json")
        try Data("{}".utf8).write(to: dummyProposal)

        // Real Persona data path must be rejected without touching it
        let realPersonaData = URL(fileURLWithPath: SpacesMCPClient.realUserHomeDirectory())
            .appendingPathComponent(".persona/extensions/data/spaces").path
        let personaRes = try runBridge(
            args: [
                "write-confirm",
                "--data", realPersonaData,
                "--spaces-bin", Self.spacesBinary,
                "--proposal", dummyProposal.path,
                "--allow", "s1:expense",
                "--confirm",
                "--exclusive-test-copy",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(personaRes.exitCode, 2)
        XCTAssertTrue(personaRes.stdout.contains("forbidden_persona_path"))

        // A directory inside the real OS user home is not an isolated temp copy
        let realHomeCopy = URL(fileURLWithPath: SpacesMCPClient.realUserHomeDirectory())
            .appendingPathComponent("nonexistent-pa27-write-copy").path
        let homeRes = try runBridge(
            args: [
                "write-confirm",
                "--data", realHomeCopy,
                "--spaces-bin", Self.spacesBinary,
                "--proposal", dummyProposal.path,
                "--allow", "s1:expense",
                "--confirm",
                "--exclusive-test-copy",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(homeRes.exitCode, 2)
        XCTAssertTrue(homeRes.stdout.contains("write_target_not_temp_copy"))

        // A temp directory without an existing regular spaces.json copy is refused
        let emptyDir = try makeTempDir(prefix: "pa27-empty-copy")
        let missingCopy = try runBridge(
            args: [
                "write-confirm",
                "--data", emptyDir.path,
                "--spaces-bin", Self.spacesBinary,
                "--proposal", dummyProposal.path,
                "--allow", "s1:expense",
                "--confirm",
                "--exclusive-test-copy",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(missingCopy.exitCode, 2)
        XCTAssertTrue(missingCopy.stdout.contains("write_target_not_temp_copy"))

        // A writable directory outside the OS temp roots and outside home is not an isolated temp copy
        let nonTempWritableDir = "/Users/Shared"
        XCTAssertTrue(FileManager.default.isWritableFile(atPath: nonTempWritableDir))
        let nonTempRes = try runBridge(
            args: [
                "write-confirm",
                "--data", nonTempWritableDir,
                "--spaces-bin", Self.spacesBinary,
                "--proposal", dummyProposal.path,
                "--allow", "s1:expense",
                "--confirm",
                "--exclusive-test-copy",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(nonTempRes.exitCode, 2)
        XCTAssertTrue(nonTempRes.stdout.contains("write_target_not_temp_copy"))
        XCTAssertTrue(nonTempRes.stdout.contains("系统临时目录"))

        // A legitimate temp synthetic fixture still works end to end (preview + exclusive confirm)
        let root = try makeTempDir(prefix: "pa27-temp-ok")
        let tempHome = try makeTempDir(prefix: "pa27-temp-ok-home")
        let (dataDir, _, beforeHash) = try makeStandardFixture(root: root)
        let tempProposal = tempHome.appendingPathComponent("proposal.json")
        let preview = try runBridge(args: writePreviewArgs(dataDir: dataDir, outFile: tempProposal), isolatedHome: tempHome)
        XCTAssertEqual(preview.exitCode, 0, "temp preview failed: \(preview.stdout) \(preview.stderr)")
        let confirm = try runBridge(
            args: [
                "write-confirm",
                "--data", dataDir.path,
                "--spaces-bin", Self.spacesBinary,
                "--proposal", tempProposal.path,
                "--allow", "s1:expense",
                "--confirm",
                "--exclusive-test-copy",
                "--format", "json"
            ],
            isolatedHome: tempHome
        )
        XCTAssertEqual(confirm.exitCode, 0, "temp confirm failed: \(confirm.stdout) \(confirm.stderr)")
        XCTAssertEqual((try jsonObject(confirm.stdout))["status"] as? String, "verified")
        XCTAssertNotEqual(sha256Hex(try Data(contentsOf: dataDir.appendingPathComponent("spaces.json"))), beforeHash)
    }

    // MARK: - Free exploration: clearing a field via value-json null and restoring via compensation

    func testPA27_exploration_clearFieldWithNullThenCompensateRestore() throws {
        let root = try makeTempDir(prefix: "pa27-null")
        let homeDir = try makeTempDir(prefix: "pa27-null-home")
        let (dataDir, fileURL, beforeHash) = try makeStandardFixture(root: root)
        let proposal = homeDir.appendingPathComponent("clear_proposal.json")
        let receipt = homeDir.appendingPathComponent("clear_receipt.json")
        let compProposal = homeDir.appendingPathComponent("restore_proposal.json")

        let explicitPreview = try runBridge(
            args: [
                "write-preview",
                "--data", dataDir.path,
                "--spaces-bin", Self.spacesBinary,
                "--space", "s1",
                "--category", "expense",
                "--id", "e2",
                "--allow", "s1:expense",
                "--field", "note",
                "--value-json", "null",
                "--out", proposal.path,
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(explicitPreview.exitCode, 0, "clear preview failed: \(explicitPreview.stdout) \(explicitPreview.stderr)")
        let previewJSON = try jsonObject(explicitPreview.stdout)
        XCTAssertEqual(previewJSON["old_value"] as? String, "周六地铁前午饭")
        XCTAssertTrue(previewJSON["old_value_present"] as? Bool ?? false)
        XCTAssertTrue(previewJSON["new_value"] is NSNull)

        let confirm = try runBridge(
            args: [
                "write-confirm",
                "--data", dataDir.path,
                "--spaces-bin", Self.spacesBinary,
                "--proposal", proposal.path,
                "--allow", "s1:expense",
                "--confirm",
                "--exclusive-test-copy",
                "--out", receipt.path,
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(confirm.exitCode, 0, "clear confirm failed: \(confirm.stdout) \(confirm.stderr)")
        let confirmJSON = try jsonObject(confirm.stdout)
        XCTAssertEqual(confirmJSON["status"] as? String, "verified")
        let clearedEntity = try XCTUnwrap((confirmJSON["readback"] as? [String: Any])?["entity"] as? [String: Any])
        let clearedValues = try XCTUnwrap(clearedEntity["values"] as? [String: Any])
        XCTAssertNil(clearedValues["note"])
        XCTAssertEqual(clearedValues["amount"] as? Int, 286)
        XCTAssertEqual((confirmJSON["readback"] as? [String: Any])?["changed_fields"] as? [String], ["note"])
        XCTAssertEqual(clearedEntity["title"] as? String, "午饭")

        let comp = try runBridge(
            args: [
                "write-compensate",
                "--data", dataDir.path,
                "--spaces-bin", Self.spacesBinary,
                "--receipt", receipt.path,
                "--allow", "s1:expense",
                "--out", compProposal.path,
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(comp.exitCode, 0, "restore preview failed: \(comp.stdout) \(comp.stderr)")
        let compJSON = try jsonObject(comp.stdout)
        XCTAssertTrue(compJSON["old_value"] is NSNull)
        XCTAssertEqual(compJSON["new_value"] as? String, "周六地铁前午饭")

        let restore = try runBridge(
            args: [
                "write-confirm",
                "--data", dataDir.path,
                "--spaces-bin", Self.spacesBinary,
                "--proposal", compProposal.path,
                "--allow", "s1:expense",
                "--confirm",
                "--exclusive-test-copy",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(restore.exitCode, 0, "restore confirm failed: \(restore.stdout) \(restore.stderr)")
        let restoreJSON = try jsonObject(restore.stdout)
        XCTAssertEqual(restoreJSON["status"] as? String, "verified")
        let restoredEntity = try XCTUnwrap((restoreJSON["readback"] as? [String: Any])?["entity"] as? [String: Any])
        XCTAssertEqual((restoredEntity["values"] as? [String: Any])?["note"] as? String, "周六地铁前午饭")
        XCTAssertNotEqual(sha256Hex(try Data(contentsOf: fileURL)), beforeHash)
    }

    // MARK: - Slice 4 (AC1): Replay of same confirm request does not resend

    func testPA27_AC1_replaySameConfirm_doesNotResendAndShowsVerified() throws {
        let root = try makeTempDir(prefix: "pa27-s4")
        let homeDir = try makeTempDir(prefix: "pa27-s4-home")
        let (dataDir, fileURL, _) = try makeStandardFixture(root: root)
        let proposal = homeDir.appendingPathComponent("proposal.json")
        let audit1 = homeDir.appendingPathComponent("audit1.jsonl")
        let audit2 = homeDir.appendingPathComponent("audit2.jsonl")

        let preview = try runBridge(args: writePreviewArgs(dataDir: dataDir, outFile: proposal), isolatedHome: homeDir)
        XCTAssertEqual(preview.exitCode, 0)

        let baseArgs = [
            "write-confirm",
            "--data", dataDir.path,
            "--spaces-bin", Self.spacesBinary,
            "--proposal", proposal.path,
            "--allow", "s1:expense",
            "--confirm",
            "--exclusive-test-copy",
            "--format", "json"
        ]
        let first = try runBridge(args: baseArgs + ["--audit-log", audit1.path], isolatedHome: homeDir)
        XCTAssertEqual(first.exitCode, 0, "first confirm failed: \(first.stdout) \(first.stderr)")
        let afterFirstHash = sha256Hex(try Data(contentsOf: fileURL))
        let firstJSON = try jsonObject(first.stdout)
        XCTAssertEqual(firstJSON["status"] as? String, "verified")
        XCTAssertEqual(firstJSON["write_calls_sent"] as? Int, 1)

        let second = try runBridge(args: baseArgs + ["--audit-log", audit2.path], isolatedHome: homeDir)
        XCTAssertEqual(second.exitCode, 0, "replay confirm failed: \(second.stdout) \(second.stderr)")
        let secondJSON = try jsonObject(second.stdout)
        XCTAssertEqual(secondJSON["status"] as? String, "already_applied")
        XCTAssertEqual(secondJSON["verified"] as? Bool, true)
        XCTAssertEqual(secondJSON["write_attempted"] as? Bool, false)
        XCTAssertEqual(secondJSON["write_calls_sent"] as? Int, 0)
        XCTAssertEqual(secondJSON["retried"] as? Bool, false)
        XCTAssertEqual(secondJSON["preview_digest"] as? String, firstJSON["preview_digest"] as? String)
        let replayEntity = try XCTUnwrap((secondJSON["readback"] as? [String: Any])?["entity"] as? [String: Any])
        let replayValues = try XCTUnwrap(replayEntity["values"] as? [String: Any])
        XCTAssertEqual(replayValues["note"] as? String, "周六地铁前午饭（已核对）")
        XCTAssertEqual(replayValues["amount"] as? Int, 286)

        // No new write call on replay; state unchanged
        let audit2Lines = try parseAuditLog(audit2)
        XCTAssertFalse(audit2Lines.contains { ($0["tool"] as? String) == "entity_write" })
        XCTAssertEqual(sha256Hex(try Data(contentsOf: fileURL)), afterFirstHash)
    }
}

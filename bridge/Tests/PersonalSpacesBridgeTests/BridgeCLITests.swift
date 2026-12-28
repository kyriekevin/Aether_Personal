import Foundation
import CryptoKit
import PersonalSpacesBridge
import XCTest

final class BridgeCLITests: XCTestCase {
    private static let defaultSpacesBinary: String = (try? SpacesMCPClient.resolveDefaultSpacesBinaryPath()) ?? ""

    private struct MissingBridgeBinaryError: Error, CustomStringConvertible {
        let path: String
        var description: String { "pa-bridge binary not found at \(path)" }
    }

    private func bridgeBinaryURL() throws -> URL {
        // Locate compiled pa-bridge executable next to the test bundle
        let bundleURL = Bundle(for: type(of: self)).bundleURL
        let buildDir = bundleURL.deletingLastPathComponent()
        let direct = buildDir.appendingPathComponent("pa-bridge")
        if FileManager.default.isExecutableFile(atPath: direct.path) {
            return direct
        }
        XCTFail("pa-bridge binary not found at \(direct.path); run `swift build` before `swift test`")
        throw MissingBridgeBinaryError(path: direct.path)
    }

    private struct CLIResult {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    private func runBridge(
        args: [String],
        isolatedHome: URL,
        extraEnv: [String: String] = [:]
    ) throws -> CLIResult {
        let process = Process()
        process.executableURL = try bridgeBinaryURL()
        process.arguments = args
        var env: [String: String] = [
            "HOME": isolatedHome.path,
            "TMPDIR": isolatedHome.path,
            "PATH": "/usr/bin:/bin",
            "PERSONA_SPACES_DATA": isolatedHome.path
        ]
        for (k, v) in extraEnv {
            env[k] = v
        }
        process.environment = env
        process.currentDirectoryURL = isolatedHome

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        try process.run()
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        return CLIResult(
            exitCode: process.terminationStatus,
            stdout: String(decoding: outData, as: UTF8.self),
            stderr: String(decoding: errData, as: UTF8.self)
        )
    }

    private func makeTempDir(prefix: String = "pa-bridge-test") throws -> URL {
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

    private func writeFixture(_ object: Any, to dir: URL) throws -> (URL, String) {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        let file = dir.appendingPathComponent("spaces.json")
        try data.write(to: file)
        return (file, sha256Hex(data))
    }

    // MARK: - Slice 1 (AC1): Same-title different-ID pagination (page-size 1), ID lookup, category isolation

    func testAC1_sameTitleDifferentIDs_pageSize1_previewAndLookupAndCategoryIsolation() throws {
        let dataDir = try makeTempDir(prefix: "ac1-data")
        let homeDir = try makeTempDir(prefix: "ac1-home")

        let fixture: [String: Any] = [
            "format": 1,
            "seq": 10,
            "spaces": [
                [
                    "id": "s1",
                    "name": "合成账本",
                    "types": [
                        [
                            "key": "expense",
                            "name": "支出",
                            "props": [
                                ["key": "amount", "name": "金额", "kind": "number"],
                                ["key": "note", "name": "备注", "kind": "text"]
                            ],
                            "flow": [
                                ["name": "待核", "phase": "todo"],
                                ["name": "已核", "phase": "done"]
                            ]
                        ],
                        [
                            "key": "secret",
                            "name": "隐私备忘",
                            "props": [
                                ["key": "secret_body", "name": "内容", "kind": "text"]
                            ],
                            "flow": [
                                ["name": "草稿", "phase": "todo"],
                                ["name": "完成", "phase": "done"]
                            ]
                        ]
                    ],
                    "entities": [
                        [
                            "id": "e2",
                            "type": "expense",
                            "title": "午饭",
                            "status": "已核",
                            "values": ["amount": 286, "note": "第一笔午饭"],
                            "created": "2026-12-26T04:34:00Z",
                            "updated": "2026-12-26T04:34:00Z"
                        ],
                        [
                            "id": "e3",
                            "type": "expense",
                            "title": "午饭",
                            "status": "已核",
                            "values": ["amount": 120, "note": "第二笔午饭"],
                            "created": "2026-12-26T04:35:00Z",
                            "updated": "2026-12-26T04:35:00Z"
                        ],
                        [
                            "id": "e9",
                            "type": "secret",
                            "title": "绝密标题不应该出现",
                            "status": "完成",
                            "values": ["secret_body": "TOP_SECRET_VALUE"],
                            "created": "2026-12-26T04:36:00Z",
                            "updated": "2026-12-26T04:36:00Z"
                        ]
                    ]
                ]
            ]
        ]
        let (fileURL, beforeHash) = try writeFixture(fixture, to: dataDir)

        // 1. Preview with page-size 1
        let preview = try runBridge(
            args: [
                "preview",
                "--data", dataDir.path,
                "--spaces-bin", Self.defaultSpacesBinary,
                "--space", "s1",
                "--category", "expense",
                "--allow", "s1:expense",
                "--page-size", "1",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(preview.exitCode, 0, "preview failed: \(preview.stderr)")
        XCTAssertFalse(preview.stdout.contains("绝密标题不应该出现"), "Unrelated category title leaked!")
        XCTAssertFalse(preview.stdout.contains("TOP_SECRET_VALUE"), "Unrelated category value leaked!")

        let previewJSON = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(preview.stdout.utf8)) as? [String: Any]
        )
        XCTAssertEqual(previewJSON["snapshot_mode"] as? String, "non_transactional_snapshot")
        XCTAssertEqual(previewJSON["total"] as? Int, 2)
        XCTAssertEqual(previewJSON["page_size"] as? Int, 1)
        XCTAssertEqual(previewJSON["pages_fetched"] as? Int, 2)
        XCTAssertNotNil(previewJSON["content_fingerprint"] as? String)
        XCTAssertNotNil(previewJSON["observed_at"] as? String)
        XCTAssertNil(previewJSON["mcp_audit"], "Main JSON output must not expose mcp_audit diagnostic field")

        let entities = try XCTUnwrap(previewJSON["entities"] as? [[String: Any]])
        XCTAssertEqual(entities.count, 2, "Expected both same-title records across 2 pages of size 1")
        let ids = Set(entities.compactMap { $0["id"] as? String })
        XCTAssertEqual(ids, Set(["e2", "e3"]))

        // 2. Lookup by ID e2
        let lookupE2 = try runBridge(
            args: [
                "lookup",
                "--data", dataDir.path,
                "--spaces-bin", Self.defaultSpacesBinary,
                "--space", "s1",
                "--category", "expense",
                "--id", "e2",
                "--allow", "s1:expense",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(lookupE2.exitCode, 0, "lookup e2 failed: \(lookupE2.stderr)")
        let e2JSON = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(lookupE2.stdout.utf8)) as? [String: Any]
        )
        XCTAssertNil(e2JSON["mcp_audit"], "Lookup JSON output must not expose mcp_audit")
        let e2Entity = try XCTUnwrap(e2JSON["entity"] as? [String: Any])
        XCTAssertEqual(e2Entity["id"] as? String, "e2")
        XCTAssertEqual((e2Entity["values"] as? [String: Any])?["amount"] as? Int, 286)
        let e2Prov = try XCTUnwrap(e2Entity["provenance"] as? [String: Any])
        XCTAssertEqual(e2Prov["space_id"] as? String, "s1")
        XCTAssertEqual(e2Prov["category_key"] as? String, "expense")
        XCTAssertEqual(e2Prov["entity_id"] as? String, "e2")
        XCTAssertNotNil(e2Prov["source_instance"] as? String)
        XCTAssertNotNil(e2Prov["fingerprint"] as? String)
        XCTAssertNotNil(e2Prov["observed_at"] as? String)

        // 3. Lookup by ID e3 (must NOT return e2!)
        let lookupE3 = try runBridge(
            args: [
                "lookup",
                "--data", dataDir.path,
                "--spaces-bin", Self.defaultSpacesBinary,
                "--space", "s1",
                "--category", "expense",
                "--id", "e3",
                "--allow", "s1:expense",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(lookupE3.exitCode, 0, "lookup e3 failed: \(lookupE3.stderr)")
        let e3JSON = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(lookupE3.stdout.utf8)) as? [String: Any]
        )
        let e3Entity = try XCTUnwrap(e3JSON["entity"] as? [String: Any])
        XCTAssertEqual(e3Entity["id"] as? String, "e3")
        XCTAssertEqual((e3Entity["values"] as? [String: Any])?["amount"] as? Int, 120)

        // 4. Fixture bytes completely unchanged
        let afterHash = sha256Hex(try Data(contentsOf: fileURL))
        XCTAssertEqual(afterHash, beforeHash)

        // 5. Categories list only shows explicitly allowed category, hiding secret
        let cats = try runBridge(
            args: [
                "categories",
                "--data", dataDir.path,
                "--spaces-bin", Self.defaultSpacesBinary,
                "--allow", "s1:expense",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(cats.exitCode, 0, "categories failed: \(cats.stderr)")
        XCTAssertFalse(cats.stdout.contains("secret"))
        XCTAssertFalse(cats.stdout.contains("隐私备忘"))
        let catsJSON = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(cats.stdout.utf8)) as? [String: Any]
        )
        XCTAssertNil(catsJSON["mcp_audit"], "Categories JSON output must not expose mcp_audit")
        let catList = try XCTUnwrap(catsJSON["categories"] as? [[String: Any]])
        XCTAssertEqual(catList.count, 1)
        XCTAssertEqual(catList[0]["category_key"] as? String, "expense")
    }

    // MARK: - Boundary Stub Helper (System Boundary Only)

    private func makeExecutableScript(in dir: URL, name: String, body: String) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try Data(body.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    // MARK: - Slice 2 (AC2): Same-total mid-scan replacement across 2 rounds -> unstable & no new package; missing schema -> no JSON fallback

    func testAC2_sameTotalReplacedAcrossTwoRounds_returnsUnstableAndPublishesNoOutput() throws {
        let dataDir = try makeTempDir(prefix: "ac2-unstable-data")
        let homeDir = try makeTempDir(prefix: "ac2-unstable-home")
        let binDir = try makeTempDir(prefix: "ac2-unstable-bin")
        let outFile = homeDir.appendingPathComponent("published-preview.json")

        // Boundary stub simulating a live store where 1 of 2 items is replaced (same total=2)
        // between every scan so both Round 1 and Round 2 fail fingerprint comparison.
        let stubScript = """
        #!/usr/bin/python3
        import json, sys

        snapshots = [
            [
                {"id": "e2", "type": "expense", "title": "午饭", "status": "已核", "phase": "done", "values": {"amount": 286}, "created": "2026-12-26T04:34:00Z", "updated": "2026-12-26T04:34:00Z"},
                {"id": "e3", "type": "expense", "title": "午饭", "status": "已核", "phase": "done", "values": {"amount": 120}, "created": "2026-12-26T04:35:00Z", "updated": "2026-12-26T04:35:00Z"},
            ],
            [
                {"id": "e2", "type": "expense", "title": "午饭", "status": "已核", "phase": "done", "values": {"amount": 286}, "created": "2026-12-26T04:34:00Z", "updated": "2026-12-26T04:34:00Z"},
                {"id": "e4", "type": "expense", "title": "午饭", "status": "已核", "phase": "done", "values": {"amount": 999}, "created": "2026-12-26T04:35:00Z", "updated": "2026-12-26T04:35:00Z"},
            ],
            [
                {"id": "e2", "type": "expense", "title": "午饭", "status": "已核", "phase": "done", "values": {"amount": 286}, "created": "2026-12-26T04:34:00Z", "updated": "2026-12-26T04:34:00Z"},
                {"id": "e5", "type": "expense", "title": "午饭", "status": "已核", "phase": "done", "values": {"amount": 777}, "created": "2026-12-26T04:35:00Z", "updated": "2026-12-26T04:35:00Z"},
            ],
            [
                {"id": "e2", "type": "expense", "title": "午饭", "status": "已核", "phase": "done", "values": {"amount": 286}, "created": "2026-12-26T04:34:00Z", "updated": "2026-12-26T04:34:00Z"},
                {"id": "e6", "type": "expense", "title": "午饭", "status": "已核", "phase": "done", "values": {"amount": 555}, "created": "2026-12-26T04:35:00Z", "updated": "2026-12-26T04:35:00Z"},
            ],
        ]
        scan_index = -1
        for line in sys.stdin:
            line = line.strip()
            if not line:
                continue
            msg = json.loads(line)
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
                ]}
            elif method == "tools/call":
                name = msg["params"]["name"]
                args = msg["params"].get("arguments", {})
                if name == "schema":
                    sc = {"id": "s1", "name": "Demo", "types": [{"key": "expense", "name": "支出", "count": 2, "props": [{"key": "amount", "name": "金额", "kind": "number"}], "flow": [{"name": "待核", "phase": "todo"}, {"name": "已核", "phase": "done"}]}]}
                    res = {"isError": False, "content": [{"type": "text", "text": json.dumps(sc)}], "structuredContent": sc}
                elif name == "query":
                    offset = args.get("offset", 0)
                    limit = args.get("limit", 1)
                    if offset == 0:
                        scan_index += 1
                    snap = snapshots[min(scan_index, len(snapshots) - 1)]
                    page = snap[offset:offset + limit]
                    sc = {"total": len(snap), "groups": [{"key": "", "name": "", "count": len(snap)}], "entities": page}
                    res = {"isError": False, "content": [{"type": "text", "text": json.dumps(sc)}], "structuredContent": sc}
                else:
                    res = {"isError": True, "content": [{"type": "text", "text": "disallowed"}]}
            else:
                res = {}
            sys.stdout.write(json.dumps({"jsonrpc": "2.0", "id": mid, "result": res}) + "\\n")
            sys.stdout.flush()
        """
        let stubBin = try makeExecutableScript(in: binDir, name: "spaces-unstable-stub", body: stubScript)

        let res = try runBridge(
            args: [
                "preview",
                "--data", dataDir.path,
                "--spaces-bin", stubBin.path,
                "--space", "s1",
                "--category", "expense",
                "--allow", "s1:expense",
                "--page-size", "1",
                "--out", outFile.path,
                "--format", "json"
            ],
            isolatedHome: homeDir
        )

        XCTAssertEqual(res.exitCode, 14, "Expected snapshot_unstable exit code 14, got \(res.exitCode): \(res.stdout)")
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(res.stdout.utf8)) as? [String: Any])
        let err = try XCTUnwrap(json["error"] as? [String: Any])
        XCTAssertEqual(err["code"] as? String, "snapshot_unstable")
        XCTAssertFalse(FileManager.default.fileExists(atPath: outFile.path), "No output/package may be published when unstable!")
    }

    func testAC2_singleTransientReplacement_succeedsOnSecondRoundRetry() throws {
        let dataDir = try makeTempDir(prefix: "ac2-retry-data")
        let homeDir = try makeTempDir(prefix: "ac2-retry-home")
        let binDir = try makeTempDir(prefix: "ac2-retry-bin")
        let outFile = homeDir.appendingPathComponent("published-retry.json")

        let stubScript = """
        #!/usr/bin/python3
        import json, sys

        snapshots = [
            [
                {"id": "e2", "type": "expense", "title": "午饭", "status": "已核", "phase": "done", "values": {"amount": 286}, "created": "2026-12-26T04:34:00Z", "updated": "2026-12-26T04:34:00Z"},
                {"id": "e3", "type": "expense", "title": "午饭", "status": "已核", "phase": "done", "values": {"amount": 120}, "created": "2026-12-26T04:35:00Z", "updated": "2026-12-26T04:35:00Z"},
            ],
            [
                {"id": "e2", "type": "expense", "title": "午饭", "status": "已核", "phase": "done", "values": {"amount": 286}, "created": "2026-12-26T04:34:00Z", "updated": "2026-12-26T04:34:00Z"},
                {"id": "e4", "type": "expense", "title": "午饭", "status": "已核", "phase": "done", "values": {"amount": 350}, "created": "2026-12-26T04:35:00Z", "updated": "2026-12-26T04:35:00Z"},
            ],
            [
                {"id": "e2", "type": "expense", "title": "午饭", "status": "已核", "phase": "done", "values": {"amount": 286}, "created": "2026-12-26T04:34:00Z", "updated": "2026-12-26T04:34:00Z"},
                {"id": "e4", "type": "expense", "title": "午饭", "status": "已核", "phase": "done", "values": {"amount": 350}, "created": "2026-12-26T04:35:00Z", "updated": "2026-12-26T04:35:00Z"},
            ],
            [
                {"id": "e2", "type": "expense", "title": "午饭", "status": "已核", "phase": "done", "values": {"amount": 286}, "created": "2026-12-26T04:34:00Z", "updated": "2026-12-26T04:34:00Z"},
                {"id": "e4", "type": "expense", "title": "午饭", "status": "已核", "phase": "done", "values": {"amount": 350}, "created": "2026-12-26T04:35:00Z", "updated": "2026-12-26T04:35:00Z"},
            ],
        ]
        scan_index = -1
        for line in sys.stdin:
            line = line.strip()
            if not line:
                continue
            msg = json.loads(line)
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
                ]}
            elif method == "tools/call":
                name = msg["params"]["name"]
                args = msg["params"].get("arguments", {})
                if name == "schema":
                    sc = {"id": "s1", "name": "Demo", "types": [{"key": "expense", "name": "支出", "count": 2, "props": [{"key": "amount", "name": "金额", "kind": "number"}], "flow": [{"name": "待核", "phase": "todo"}, {"name": "已核", "phase": "done"}]}]}
                    res = {"isError": False, "content": [{"type": "text", "text": json.dumps(sc)}], "structuredContent": sc}
                elif name == "query":
                    offset = args.get("offset", 0)
                    limit = args.get("limit", 1)
                    if offset == 0:
                        scan_index += 1
                    snap = snapshots[min(scan_index, len(snapshots) - 1)]
                    page = snap[offset:offset + limit]
                    sc = {"total": len(snap), "groups": [{"key": "", "name": "", "count": len(snap)}], "entities": page}
                    res = {"isError": False, "content": [{"type": "text", "text": json.dumps(sc)}], "structuredContent": sc}
                else:
                    res = {"isError": True, "content": [{"type": "text", "text": "disallowed"}]}
            else:
                res = {}
            sys.stdout.write(json.dumps({"jsonrpc": "2.0", "id": mid, "result": res}) + "\\n")
            sys.stdout.flush()
        """
        let stubBin = try makeExecutableScript(in: binDir, name: "spaces-retry-stub", body: stubScript)

        let res = try runBridge(
            args: [
                "preview",
                "--data", dataDir.path,
                "--spaces-bin", stubBin.path,
                "--space", "s1",
                "--category", "expense",
                "--allow", "s1:expense",
                "--page-size", "1",
                "--out", outFile.path,
                "--format", "json"
            ],
            isolatedHome: homeDir
        )

        XCTAssertEqual(res.exitCode, 0, "Expected retry success, got \(res.exitCode): \(res.stdout)")
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(res.stdout.utf8)) as? [String: Any])
        XCTAssertEqual(json["verification_rounds"] as? Int, 2)
        let entities = try XCTUnwrap(json["entities"] as? [[String: Any]])
        XCTAssertEqual(Set(entities.compactMap { $0["id"] as? String }), Set(["e2", "e4"]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outFile.path))
    }

    func testAC2_missingSchemaToolOrPermission_failsExplicitlyWithoutJSONFallback() throws {
        let dataDir = try makeTempDir(prefix: "ac2-noschema-data")
        let homeDir = try makeTempDir(prefix: "ac2-noschema-home")
        let binDir = try makeTempDir(prefix: "ac2-noschema-bin")

        // Put a REAL readable spaces.json on disk to prove the bridge NEVER falls back to reading it!
        let fixture: [String: Any] = [
            "format": 1,
            "seq": 2,
            "spaces": [[
                "id": "s1",
                "name": "Demo",
                "types": [["key": "expense", "name": "支出", "props": [], "flow": [["name": "a", "phase": "todo"], ["name": "b", "phase": "done"]]]],
                "entities": [["id": "e2", "type": "expense", "title": "不应兜底读取的标题", "status": "b", "values": [:], "created": "2026-12-26T04:34:00Z", "updated": "2026-12-26T04:34:00Z"]]
            ]]
        ]
        _ = try writeFixture(fixture, to: dataDir)

        // Case A: tools/list omits schema
        let noSchemaToolStub = """
        #!/usr/bin/python3
        import json, sys
        for line in sys.stdin:
            line = line.strip()
            if not line: continue
            msg = json.loads(line)
            if "id" not in msg: continue
            mid, method = msg["id"], msg["method"]
            if method == "initialize":
                res = {"protocolVersion": "2025-06-18", "capabilities": {"tools": {}}, "serverInfo": {"name": "spaces", "version": "0.8.0"}}
            elif method == "tools/list":
                res = {"tools": [{"name": "query", "annotations": {"readOnlyHint": True}, "inputSchema": {"type": "object", "properties": {"space": {}, "type": {}, "id": {}, "limit": {}, "offset": {}, "sort": {}}}}]}
            else:
                res = {"isError": True, "content": [{"type": "text", "text": "unexpected"}]}
            sys.stdout.write(json.dumps({"jsonrpc": "2.0", "id": mid, "result": res}) + "\\n")
            sys.stdout.flush()
        """
        let stubA = try makeExecutableScript(in: binDir, name: "spaces-no-schema-tool", body: noSchemaToolStub)

        let resA = try runBridge(
            args: [
                "preview",
                "--data", dataDir.path,
                "--spaces-bin", stubA.path,
                "--space", "s1",
                "--category", "expense",
                "--allow", "s1:expense",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(resA.exitCode, 13, "Expected schema_unavailable (13), got \(resA.exitCode): \(resA.stdout)")
        XCTAssertFalse(resA.stdout.contains("不应兜底读取的标题"), "Must NEVER fall back to reading raw spaces.json!")
        let jsonA = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(resA.stdout.utf8)) as? [String: Any])
        XCTAssertEqual((jsonA["error"] as? [String: Any])?["code"] as? String, "schema_unavailable")

        // Case B: schema present in tools/list, but server denies schema permission on call
        let deniedSchemaStub = """
        #!/usr/bin/python3
        import json, sys
        for line in sys.stdin:
            line = line.strip()
            if not line: continue
            msg = json.loads(line)
            if "id" not in msg: continue
            mid, method = msg["id"], msg["method"]
            if method == "initialize":
                res = {"protocolVersion": "2025-06-18", "capabilities": {"tools": {}}, "serverInfo": {"name": "spaces", "version": "0.8.0"}}
            elif method == "tools/list":
                res = {"tools": [
                    {"name": "schema", "annotations": {"readOnlyHint": True}, "inputSchema": {"type": "object", "properties": {"space": {}}}},
                    {"name": "query", "annotations": {"readOnlyHint": True}, "inputSchema": {"type": "object", "properties": {"space": {}, "type": {}, "id": {}, "limit": {}, "offset": {}, "sort": {}}}},
                ]}
            elif method == "tools/call":
                res = {"isError": True, "content": [{"type": "text", "text": "schema permission denied"}]}
            else:
                res = {}
            sys.stdout.write(json.dumps({"jsonrpc": "2.0", "id": mid, "result": res}) + "\\n")
            sys.stdout.flush()
        """
        let stubB = try makeExecutableScript(in: binDir, name: "spaces-schema-denied", body: deniedSchemaStub)

        let resB = try runBridge(
            args: [
                "preview",
                "--data", dataDir.path,
                "--spaces-bin", stubB.path,
                "--space", "s1",
                "--category", "expense",
                "--allow", "s1:expense",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(resB.exitCode, 13, "Expected schema_unavailable (13), got \(resB.exitCode): \(resB.stdout)")
        XCTAssertFalse(resB.stdout.contains("不应兜底读取的标题"), "Must NEVER fall back to reading raw spaces.json!")
    }

    // MARK: - Slice 3 (AC3): 1-phase invalid type, empty store, access denied -> 3 distinct results + unchanged fixture bytes

    func testAC3_invalidOnePhase_emptyStore_accessDenied_areDistinctAndPreserveBytes() throws {
        let homeDir = try makeTempDir(prefix: "ac3-home")

        // 1. One-phase invalid type (rejected by real spaces-darwin-arm64)
        let badDir = try makeTempDir(prefix: "ac3-onephase")
        let badFixture: [String: Any] = [
            "format": 1,
            "seq": 1,
            "spaces": [[
                "id": "s1",
                "name": "BadSpace",
                "types": [[
                    "key": "bad",
                    "name": "BadType",
                    "props": [],
                    "flow": [["name": "only_one", "phase": "todo"]]
                ]],
                "entities": []
            ]]
        ]
        let (badFile, badHashBefore) = try writeFixture(badFixture, to: badDir)
        let badRes = try runBridge(
            args: [
                "preview",
                "--data", badDir.path,
                "--spaces-bin", Self.defaultSpacesBinary,
                "--space", "s1",
                "--category", "bad",
                "--allow", "s1:bad",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(badRes.exitCode, 10, "Expected invalid_schema (10), got \(badRes.exitCode): \(badRes.stdout)")
        let badJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(badRes.stdout.utf8)) as? [String: Any])
        let badCode = try XCTUnwrap((badJSON["error"] as? [String: Any])?["code"] as? String)
        XCTAssertEqual(badCode, "invalid_schema")
        XCTAssertEqual(sha256Hex(try Data(contentsOf: badFile)), badHashBefore)

        // 2. Empty store (spaces: [])
        let emptyDir = try makeTempDir(prefix: "ac3-empty")
        let emptyFixture: [String: Any] = ["format": 1, "seq": 0, "spaces": []]
        let (emptyFile, emptyHashBefore) = try writeFixture(emptyFixture, to: emptyDir)
        let emptyRes = try runBridge(
            args: [
                "preview",
                "--data", emptyDir.path,
                "--spaces-bin", Self.defaultSpacesBinary,
                "--space", "s1",
                "--category", "expense",
                "--allow", "s1:expense",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(emptyRes.exitCode, 11, "Expected empty_store (11), got \(emptyRes.exitCode): \(emptyRes.stdout)")
        let emptyJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(emptyRes.stdout.utf8)) as? [String: Any])
        let emptyCode = try XCTUnwrap((emptyJSON["error"] as? [String: Any])?["code"] as? String)
        XCTAssertEqual(emptyCode, "empty_store")
        XCTAssertEqual(sha256Hex(try Data(contentsOf: emptyFile)), emptyHashBefore)

        // 3a. Access denied via OS file permission (chmod 000)
        let deniedDir = try makeTempDir(prefix: "ac3-denied")
        let validFixture: [String: Any] = [
            "format": 1,
            "seq": 2,
            "spaces": [[
                "id": "s1",
                "name": "Demo",
                "types": [
                    ["key": "expense", "name": "支出", "props": [], "flow": [["name": "a", "phase": "todo"], ["name": "b", "phase": "done"]]],
                    ["key": "secret", "name": "隐私", "props": [], "flow": [["name": "a", "phase": "todo"], ["name": "b", "phase": "done"]]]
                ],
                "entities": [
                    ["id": "e9", "type": "secret", "title": "不应泄漏的隐私条目", "status": "b", "values": [:], "created": "2026-12-26T04:34:00Z", "updated": "2026-12-26T04:34:00Z"]
                ]
            ]]
        ]
        let (deniedFile, deniedHashBefore) = try writeFixture(validFixture, to: deniedDir)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: deniedFile.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: deniedFile.path)
        }

        let deniedRes = try runBridge(
            args: [
                "preview",
                "--data", deniedDir.path,
                "--spaces-bin", Self.defaultSpacesBinary,
                "--space", "s1",
                "--category", "expense",
                "--allow", "s1:expense",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: deniedFile.path)

        XCTAssertEqual(deniedRes.exitCode, 12, "Expected access_denied (12), got \(deniedRes.exitCode): \(deniedRes.stdout)")
        let deniedJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(deniedRes.stdout.utf8)) as? [String: Any])
        let deniedCode = try XCTUnwrap((deniedJSON["error"] as? [String: Any])?["code"] as? String)
        XCTAssertEqual(deniedCode, "access_denied")
        XCTAssertEqual(sha256Hex(try Data(contentsOf: deniedFile)), deniedHashBefore)

        // 3b. Access denied when looking up an entity ID that belongs to an unallowed category
        let crossCatRes = try runBridge(
            args: [
                "lookup",
                "--data", deniedDir.path,
                "--spaces-bin", Self.defaultSpacesBinary,
                "--space", "s1",
                "--category", "expense",
                "--id", "e9",
                "--allow", "s1:expense",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(crossCatRes.exitCode, 12)
        XCTAssertFalse(crossCatRes.stdout.contains("不应泄漏的隐私条目"))

        // Pairwise distinct exit codes and error codes
        XCTAssertEqual(Set([badRes.exitCode, emptyRes.exitCode, deniedRes.exitCode]).count, 3)
        XCTAssertEqual(Set([badCode, emptyCode, deniedCode]).count, 3)
    }

    // MARK: - Slice 4: Exploratory counterexamples (CJK/special chars, multi-space isolation, empty optional props, tied timestamps, field allowlist, incompatible format, security guardrails)

    func testSlice4_exploratoryCounterexamples_cjkMultiSpaceEmptyPropsTiesAndFieldAllowlist() throws {
        let dataDir = try makeTempDir(prefix: "slice4-explore-data")
        let homeDir = try makeTempDir(prefix: "slice4-explore-home")
        let auditFile = homeDir.appendingPathComponent("audit.jsonl")

        let fixture: [String: Any] = [
            "format": 1,
            "seq": 20,
            "spaces": [
                [
                    "id": "s1",
                    "name": "健康与饮食",
                    "types": [[
                        "key": "meal_drink",
                        "name": "饮食记录",
                        "props": [
                            ["key": "caffeine_mg", "name": "咖啡因", "kind": "number"],
                            ["key": "note", "name": "私密备注", "kind": "text"]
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
                            "values": ["caffeine_mg": 120, "note": "不应透出的私密备注A"],
                            "created": "2026-12-26T04:34:00Z",
                            "updated": "2026-12-26T04:34:00Z"
                        ],
                        [
                            "id": "m2",
                            "type": "meal_drink",
                            "title": "冰美式 \"特浓\"\n加冰 ☕",
                            "status": "已归档",
                            "values": [:] as [String: Any],
                            "created": "2026-12-26T04:34:00Z",
                            "updated": "2026-12-26T04:34:00Z"
                        ],
                        [
                            "id": "m3",
                            "type": "meal_drink",
                            "title": "冰美式 \"特浓\"\n加冰 ☕",
                            "status": "已确认",
                            "values": ["caffeine_mg": NSNull(), "note": "不应透出的私密备注C"],
                            "created": "2026-12-26T04:34:00Z",
                            "updated": "2026-12-26T04:34:00Z"
                        ]
                    ]
                ],
                [
                    "id": "s2",
                    "name": "独立私人空间",
                    "types": [[
                        "key": "private_log",
                        "name": "私密日志",
                        "props": [],
                        "flow": [["name": "草稿", "phase": "todo"], ["name": "完成", "phase": "done"]]
                    ]],
                    "entities": [[
                        "id": "p1",
                        "type": "private_log",
                        "title": "另一个空间的隐私标题",
                        "status": "完成",
                        "values": [:] as [String: Any],
                        "created": "2026-12-26T05:00:00Z",
                        "updated": "2026-12-26T05:00:00Z"
                    ]]
                ]
            ]
        ]
        let (fileURL, beforeHash) = try writeFixture(fixture, to: dataDir)

        // Full preview with page-size 1 and restricted --allow-fields caffeine_mg
        let res = try runBridge(
            args: [
                "preview",
                "--data", dataDir.path,
                "--spaces-bin", Self.defaultSpacesBinary,
                "--space", "s1",
                "--category", "meal_drink",
                "--allow", "s1:meal_drink",
                "--allow-fields", "caffeine_mg",
                "--page-size", "1",
                "--clock", "2026-12-26T04:34:00Z",
                "--audit-log", auditFile.path,
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(res.exitCode, 0, "preview failed: \(res.stdout) \(res.stderr)")
        XCTAssertFalse(res.stdout.contains("另一个空间的隐私标题"))
        XCTAssertFalse(res.stdout.contains("不应透出的私密备注"))

        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(res.stdout.utf8)) as? [String: Any])
        XCTAssertEqual(json["total"] as? Int, 3)
        XCTAssertEqual(json["pages_fetched"] as? Int, 3)
        XCTAssertEqual(json["observed_at"] as? String, "2026-12-26T04:34:00Z")
        let entities = try XCTUnwrap(json["entities"] as? [[String: Any]])
        XCTAssertEqual(Set(entities.compactMap { $0["id"] as? String }), Set(["m10", "m2", "m3"]))
        for entity in entities {
            let vals = try XCTUnwrap(entity["values"] as? [String: Any])
            XCTAssertNil(vals["note"], "Unpermitted field 'note' must be stripped")
        }

        // Audit log proves ZERO write tool calls
        let auditText = try String(contentsOf: auditFile, encoding: .utf8)
        let forbiddenWriteTools = ["entity_write", "delete", "space_write", "type_write", "entity_derive", "trip_setup", "trip_shift", "trip_import_apply", "trip_split_apply", "trip_restore_booking"]
        for forbidden in forbiddenWriteTools {
            XCTAssertFalse(auditText.contains(forbidden), "Audit log must never contain write tool \(forbidden)")
        }

        // Human-readable text UI format works and shows Chinese snapshot, page info, global index & provenance markers
        let textRes = try runBridge(
            args: [
                "preview",
                "--data", dataDir.path,
                "--spaces-bin", Self.defaultSpacesBinary,
                "--space", "s1",
                "--category", "meal_drink",
                "--allow", "s1:meal_drink",
                "--page-size", "1",
                "--page", "2",
                "--format", "text"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(textRes.exitCode, 0)
        XCTAssertTrue(textRes.stdout.contains("非事务快照"))
        XCTAssertTrue(textRes.stdout.contains("第 2 / 3 页"))
        XCTAssertTrue(textRes.stdout.contains("[2] 标题："))
        XCTAssertTrue(textRes.stdout.contains("出处："))
        XCTAssertFalse(textRes.stdout.contains("另一个空间的隐私标题"))

        XCTAssertEqual(sha256Hex(try Data(contentsOf: fileURL)), beforeHash)
    }

    func testSlice4_incompatibleVersion_and_securityGuardrails() throws {
        let homeDir = try makeTempDir(prefix: "slice4-sec-home")

        // 1. Incompatible data format version (format: 99) on real spaces-darwin-arm64
        let badFmtDir = try makeTempDir(prefix: "slice4-badfmt")
        let (badFmtFile, badFmtHash) = try writeFixture(["format": 99, "seq": 0, "spaces": []], to: badFmtDir)
        let badFmtRes = try runBridge(
            args: [
                "categories",
                "--data", badFmtDir.path,
                "--spaces-bin", Self.defaultSpacesBinary,
                "--allow", "s1:expense",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(badFmtRes.exitCode, 15, "Expected incompatible_version (15), got \(badFmtRes.exitCode): \(badFmtRes.stdout)")
        let badFmtJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(badFmtRes.stdout.utf8)) as? [String: Any])
        XCTAssertEqual((badFmtJSON["error"] as? [String: Any])?["code"] as? String, "incompatible_version")
        XCTAssertEqual(sha256Hex(try Data(contentsOf: badFmtFile)), badFmtHash)

        // 2. Rejects --track authorization
        let trackRes = try runBridge(
            args: [
                "preview",
                "--data", badFmtDir.path,
                "--space", "s1",
                "--category", "expense",
                "--track", "finance",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(trackRes.exitCode, 2)
        XCTAssertTrue(trackRes.stdout.contains("invalid_arguments"))

        // 3. Rejects real ~/.persona/extensions/data path without touching it
        let realPersonaData = URL(fileURLWithPath: SpacesMCPClient.realUserHomeDirectory())
            .appendingPathComponent(".persona/extensions/data/spaces").path
        let realPathRes = try runBridge(
            args: [
                "categories",
                "--data", realPersonaData,
                "--allow", "s1:expense",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(realPathRes.exitCode, 2)
        XCTAssertTrue(realPathRes.stdout.contains("forbidden_persona_path"))
    }

    // MARK: - Review Fixes Verification Tests

    func testFix1_allowFieldsEmptyReturnsZeroCustomFieldsAndRepeatedFlagsMerge() throws {
        let dataDir = try makeTempDir(prefix: "fix1-allowfields-data")
        let homeDir = try makeTempDir(prefix: "fix1-allowfields-home")
        let outFile = homeDir.appendingPathComponent("empty-fields-out.json")

        let fixture: [String: Any] = [
            "format": 1,
            "seq": 5,
            "spaces": [[
                "id": "s1",
                "name": "账本",
                "types": [[
                    "key": "expense",
                    "name": "支出",
                    "props": [
                        ["key": "amount", "name": "金额", "kind": "number"],
                        ["key": "note", "name": "备注", "kind": "text"]
                    ],
                    "flow": [
                        ["name": "待核", "phase": "todo"],
                        ["name": "已核", "phase": "done"]
                    ]
                ]],
                "entities": [[
                    "id": "e1",
                    "type": "expense",
                    "title": "咖啡",
                    "status": "已核",
                    "values": ["amount": 32, "note": "不应泄漏的备注"],
                    "created": "2026-12-26T04:34:00Z",
                    "updated": "2026-12-26T04:34:00Z"
                ]]
            ]]
        ]
        _ = try writeFixture(fixture, to: dataDir)

        // 1a. Explicit empty --allow-fields "" must allow 0 custom fields (NEVER fail-open!)
        let emptyRes = try runBridge(
            args: [
                "preview",
                "--data", dataDir.path,
                "--spaces-bin", Self.defaultSpacesBinary,
                "--space", "s1",
                "--category", "expense",
                "--allow", "s1:expense",
                "--allow-fields", "",
                "--out", outFile.path,
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(emptyRes.exitCode, 0, "empty allow-fields failed: \(emptyRes.stderr)")
        XCTAssertFalse(emptyRes.stdout.contains("不应泄漏的备注"))
        let emptyJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(emptyRes.stdout.utf8)) as? [String: Any])
        XCTAssertNil(emptyJSON["mcp_audit"], "Main JSON must not contain mcp_audit")
        let permitted = try XCTUnwrap(emptyJSON["permitted_fields"] as? [String])
        XCTAssertEqual(permitted, [])
        let entities = try XCTUnwrap(emptyJSON["entities"] as? [[String: Any]])
        XCTAssertEqual(entities.count, 1)
        let vals = try XCTUnwrap(entities[0]["values"] as? [String: Any])
        XCTAssertTrue(vals.isEmpty, "values must be {} when --allow-fields \"\" is passed, got \(vals)")

        // Verify --out file also omits mcp_audit and has empty values
        let outData = try Data(contentsOf: outFile)
        let outJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: outData) as? [String: Any])
        XCTAssertNil(outJSON["mcp_audit"], "--out package must not contain mcp_audit")

        // 1b. Explicit whitespace/comma --allow-fields " , " must also allow 0 custom fields
        let commaRes = try runBridge(
            args: [
                "lookup",
                "--data", dataDir.path,
                "--spaces-bin", Self.defaultSpacesBinary,
                "--space", "s1",
                "--category", "expense",
                "--id", "e1",
                "--allow", "s1:expense",
                "--allow-fields", " , ",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(commaRes.exitCode, 0)
        let commaJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(commaRes.stdout.utf8)) as? [String: Any])
        XCTAssertEqual(commaJSON["permitted_fields"] as? [String], [])
        let lookupVals = try XCTUnwrap((commaJSON["entity"] as? [String: Any])?["values"] as? [String: Any])
        XCTAssertTrue(lookupVals.isEmpty)

        // 1c. Repeated --allow-fields flags append & merge cleanly (matching --allow)
        let mergedRes = try runBridge(
            args: [
                "preview",
                "--data", dataDir.path,
                "--spaces-bin", Self.defaultSpacesBinary,
                "--space", "s1",
                "--category", "expense",
                "--allow", "s1:expense",
                "--allow-fields", "amount",
                "--allow-fields", "note,amount",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(mergedRes.exitCode, 0)
        let mergedJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(mergedRes.stdout.utf8)) as? [String: Any])
        XCTAssertEqual(mergedJSON["permitted_fields"] as? [String], ["amount", "note"])
        let mergedEntities = try XCTUnwrap(mergedJSON["entities"] as? [[String: Any]])
        let mergedVals = try XCTUnwrap(mergedEntities[0]["values"] as? [String: Any])
        XCTAssertEqual(mergedVals["amount"] as? Int, 32)
        XCTAssertEqual(mergedVals["note"] as? String, "不应泄漏的备注")
    }

    func testFix2_symlinkBypassBlockedAndRealAndIsolatedHomeRedacted() throws {
        let tmpRoot = try makeTempDir(prefix: "fix2-sec")
        let homeDir = try makeTempDir(prefix: "fix2-home")

        // Synthetic /.persona/ directory inside temp (NEVER touches real ~/.persona!)
        let fakePersonaSpacesDir = tmpRoot.appendingPathComponent(".persona/extensions/data/spaces", isDirectory: true)
        try FileManager.default.createDirectory(at: fakePersonaSpacesDir, withIntermediateDirectories: true)
        let (fakePersonaFile, _) = try writeFixture(["format": 1, "seq": 0, "spaces": []], to: fakePersonaSpacesDir)

        // 2a. Directory symlink -> synthetic /.persona/... must be rejected
        let symlinkDir = tmpRoot.appendingPathComponent("innocent-dir-link")
        try FileManager.default.createSymbolicLink(at: symlinkDir, withDestinationURL: fakePersonaSpacesDir)
        let dirLinkRes = try runBridge(
            args: ["categories", "--data", symlinkDir.path, "--allow", "s1:expense", "--format", "json"],
            isolatedHome: homeDir
        )
        XCTAssertEqual(dirLinkRes.exitCode, 2)
        XCTAssertTrue(dirLinkRes.stdout.contains("forbidden_persona_path"))

        // 2b. Clean directory whose internal spaces.json is a symlink -> synthetic /.persona/.../spaces.json must be rejected
        let cleanDirWithFileLink = tmpRoot.appendingPathComponent("clean-dir-file-link", isDirectory: true)
        try FileManager.default.createDirectory(at: cleanDirWithFileLink, withIntermediateDirectories: true)
        let fileSymlink = cleanDirWithFileLink.appendingPathComponent("spaces.json")
        try FileManager.default.createSymbolicLink(at: fileSymlink, withDestinationURL: fakePersonaFile)
        let fileLinkRes = try runBridge(
            args: ["categories", "--data", cleanDirWithFileLink.path, "--allow", "s1:expense", "--format", "json"],
            isolatedHome: homeDir
        )
        XCTAssertEqual(fileLinkRes.exitCode, 2)
        XCTAssertTrue(fileLinkRes.stdout.contains("forbidden_persona_path"))

        // 2c. Redaction of real OS home directory & isolated $HOME in binaryPath error detail
        let realHome = SpacesMCPClient.realUserHomeDirectory()
        let missingUnderRealHome = URL(fileURLWithPath: realHome).appendingPathComponent("nonexistent-pa-spaces-bin").path
        let safeDataDir = try makeTempDir(prefix: "fix2-safe-data")
        let binErrReal = try runBridge(
            args: [
                "categories",
                "--data", safeDataDir.path,
                "--spaces-bin", missingUnderRealHome,
                "--allow", "s1:expense",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(binErrReal.exitCode, 17)
        XCTAssertFalse(binErrReal.stdout.contains(realHome), "Real user home leaked in binaryPath detail: \(binErrReal.stdout)")
        XCTAssertTrue(binErrReal.stdout.contains("<HOME>"))

        let missingUnderIsolatedHome = homeDir.appendingPathComponent("missing-bin").path
        let binErrIso = try runBridge(
            args: [
                "categories",
                "--data", safeDataDir.path,
                "--spaces-bin", missingUnderIsolatedHome,
                "--allow", "s1:expense",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(binErrIso.exitCode, 17)
        XCTAssertFalse(binErrIso.stdout.contains(homeDir.path), "Isolated $HOME leaked in binaryPath detail: \(binErrIso.stdout)")
        XCTAssertTrue(binErrIso.stdout.contains("<HOME>"))
    }

    func testFix3_ac2_intraScanBetweenPagesReplacement_sameTotalAcrossTwoRounds_returnsUnstableAndNoOutput() throws {
        let dataDir = try makeTempDir(prefix: "fix3-intrascan-data")
        let homeDir = try makeTempDir(prefix: "fix3-intrascan-home")
        let binDir = try makeTempDir(prefix: "fix3-intrascan-bin")
        let outFile = homeDir.appendingPathComponent("intrascan-out.json")

        // True intra-scan mutation BETWEEN offset=0 and offset=1 with identical total=2:
        // At offset=0 the store has [e2, e3], returning e2.
        // Before offset=1, e3 is replaced by an earlier-sorted e1 ([e1, e2], still total=2),
        // so offset=1 returns e2 again (page-boundary shift / duplicate ID across pages).
        // Occurs in both Round 1 and Round 2 -> must abort with snapshot_unstable (14) and never write --out.
        let stubScript = """
        #!/usr/bin/python3
        import json, sys

        e1 = {"id": "e1", "type": "expense", "title": "早饭", "status": "已核", "phase": "done", "values": {"amount": 50}, "created": "2026-12-26T04:00:00Z", "updated": "2026-12-26T04:00:00Z"}
        e2 = {"id": "e2", "type": "expense", "title": "午饭", "status": "已核", "phase": "done", "values": {"amount": 286}, "created": "2026-12-26T04:34:00Z", "updated": "2026-12-26T04:34:00Z"}
        e3 = {"id": "e3", "type": "expense", "title": "午饭", "status": "已核", "phase": "done", "values": {"amount": 120}, "created": "2026-12-26T04:35:00Z", "updated": "2026-12-26T04:35:00Z"}

        for line in sys.stdin:
            line = line.strip()
            if not line:
                continue
            msg = json.loads(line)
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
                ]}
            elif method == "tools/call":
                name = msg["params"]["name"]
                args = msg["params"].get("arguments", {})
                if name == "schema":
                    sc = {"id": "s1", "name": "Demo", "types": [{"key": "expense", "name": "支出", "count": 2, "props": [{"key": "amount", "name": "金额", "kind": "number"}], "flow": [{"name": "待核", "phase": "todo"}, {"name": "已核", "phase": "done"}]}]}
                    res = {"isError": False, "content": [{"type": "text", "text": json.dumps(sc)}], "structuredContent": sc}
                elif name == "query":
                    offset = args.get("offset", 0)
                    limit = args.get("limit", 1)
                    # Mutate store between page 0 and page 1 while keeping total == 2
                    snap = [e2, e3] if offset == 0 else [e1, e2]
                    page = snap[offset:offset + limit]
                    sc = {"total": 2, "groups": [{"key": "", "name": "", "count": 2}], "entities": page}
                    res = {"isError": False, "content": [{"type": "text", "text": json.dumps(sc)}], "structuredContent": sc}
                else:
                    res = {"isError": True, "content": [{"type": "text", "text": "disallowed"}]}
            else:
                res = {}
            sys.stdout.write(json.dumps({"jsonrpc": "2.0", "id": mid, "result": res}) + "\\n")
            sys.stdout.flush()
        """
        let stubBin = try makeExecutableScript(in: binDir, name: "spaces-intrascan-stub", body: stubScript)

        let res = try runBridge(
            args: [
                "preview",
                "--data", dataDir.path,
                "--spaces-bin", stubBin.path,
                "--space", "s1",
                "--category", "expense",
                "--allow", "s1:expense",
                "--page-size", "1",
                "--out", outFile.path,
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(res.exitCode, 14, "Expected snapshot_unstable (14) on intra-scan mutation, got \(res.exitCode): \(res.stdout)")
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(res.stdout.utf8)) as? [String: Any])
        XCTAssertEqual((json["error"] as? [String: Any])?["code"] as? String, "snapshot_unstable")
        XCTAssertFalse(FileManager.default.fileExists(atPath: outFile.path), "--out file must not be written when intra-scan unstable")
    }

    func testFix4_versionAndQueryCapabilityNegotiation() throws {
        let dataDir = try makeTempDir(prefix: "fix4-ver-data")
        let homeDir = try makeTempDir(prefix: "fix4-ver-home")
        let binDir = try makeTempDir(prefix: "fix4-ver-bin")

        func makeHandshakeStub(
            name: String,
            version: String,
            queryProps: String,
            schemaProps: String = #"{"space": {}}"#,
            serverName: String = "\"spaces\"",
            extraTools: String = ""
        ) throws -> URL {
            let extraToolSuffix = extraTools.isEmpty ? "" : ", " + extraTools
            let script = """
            #!/usr/bin/python3
            import json, sys
            for line in sys.stdin:
                line = line.strip()
                if not line: continue
                msg = json.loads(line)
                if "id" not in msg: continue
                mid, method = msg["id"], msg["method"]
                if method == "initialize":
                    res = {"protocolVersion": "2025-06-18", "capabilities": {"tools": {}}, "serverInfo": {"name": \(serverName), "version": \(version)}}
                elif method == "tools/list":
                    res = {"tools": [
                        {"name": "schema", "annotations": {"readOnlyHint": True}, "inputSchema": {"type": "object", "properties": \(schemaProps)}},
                        {"name": "query", "annotations": {"readOnlyHint": True}, "inputSchema": {"type": "object", "properties": \(queryProps)}}\(extraToolSuffix)
                    ]}
                elif method == "tools/call":
                    tname = msg["params"]["name"]
                    if tname == "schema":
                        sc = {"id": "s1", "name": "Demo", "types": [{"key": "expense", "name": "支出", "count": 1, "props": [], "flow": [{"name": "待核", "phase": "todo"}, {"name": "已核", "phase": "done"}]}]}
                        res = {"isError": False, "content": [{"type": "text", "text": json.dumps(sc)}], "structuredContent": sc}
                    else:
                        sc = {"total": 0, "entities": []}
                        res = {"isError": False, "content": [{"type": "text", "text": json.dumps(sc)}], "structuredContent": sc}
                else:
                    res = {}
                sys.stdout.write(json.dumps({"jsonrpc": "2.0", "id": mid, "result": res}) + "\\n")
                sys.stdout.flush()
            """
            return try makeExecutableScript(in: binDir, name: name, body: script)
        }

        let fullProps = #"{"space": {}, "type": {}, "id": {}, "limit": {}, "offset": {}, "sort": {}}"#

        // 4a. Verified compatible 0.x versions (0.8.0, 0.10.0, 0.13.0) with valid capability schema succeed
        for validVersion in ["0.8.0", "0.10.0", "0.13.0"] {
            let stub = try makeHandshakeStub(
                name: "stub-valid-\(validVersion)",
                version: "\"\(validVersion)\"",
                queryProps: fullProps
            )
            let res = try runBridge(
                args: ["categories", "--data", dataDir.path, "--spaces-bin", stub.path, "--allow", "s1:expense", "--format", "json"],
                isolatedHome: homeDir
            )
            XCTAssertEqual(res.exitCode, 0, "Compatible Spaces version \(validVersion) must succeed, got \(res.exitCode): \(res.stdout)")
        }

        // 4b. Empty, malformed, prerelease, pre-0.8, and breaking major versions must be rejected (exit 15)
        let rejectedVersions: [(label: String, literal: String)] = [
            ("empty", "\"\""),
            ("alpha", "\"abc\""),
            ("two-part", "\"0.13\""),
            ("four-part", "\"0.13.0.1\""),
            ("v-prefix", "\"v0.13.0\""),
            ("trailing-dash", "\"0.13.0-\""),
            ("prerelease-08", "\"0.8.0-alpha.1\""),
            ("prerelease-013", "\"0.13.0-01\""),
            ("pre-08-zero", "\"0.7.0\""),
            ("pre-08-nine", "\"0.7.9\""),
            ("major-1", "\"1.0.0\""),
            ("major-2", "\"2.0.0\""),
        ]
        for item in rejectedVersions {
            let stub = try makeHandshakeStub(
                name: "stub-rej-\(item.label)",
                version: item.literal,
                queryProps: fullProps
            )
            let res = try runBridge(
                args: ["categories", "--data", dataDir.path, "--spaces-bin", stub.path, "--allow", "s1:expense", "--format", "json"],
                isolatedHome: homeDir
            )
            XCTAssertEqual(res.exitCode, 15, "Version \(item.literal) must fail with incompatible_version (15), got \(res.exitCode): \(res.stdout)")
        }

        // 4c. 0.13.0 query tool missing required offset/sort properties must be rejected (exit 15)
        let missingPropsStub = try makeHandshakeStub(
            name: "stub-missing-props-013",
            version: "\"0.13.0\"",
            queryProps: #"{"space": {}, "type": {}, "id": {}, "limit": {}}"#
        )
        let resMissingProps = try runBridge(
            args: ["categories", "--data", dataDir.path, "--spaces-bin", missingPropsStub.path, "--allow", "s1:expense", "--format", "json"],
            isolatedHome: homeDir
        )
        XCTAssertEqual(resMissingProps.exitCode, 15, "0.13.0 missing query pagination/sort params must fail with incompatible_version (15)")
        XCTAssertTrue(resMissingProps.stdout.contains("offset"))
        XCTAssertTrue(resMissingProps.stdout.contains("sort"))

        // 4d. 0.13.0 schema tool missing required space property must be rejected (exit 15)
        let missingSchemaSpaceStub = try makeHandshakeStub(
            name: "stub-missing-schema-space-013",
            version: "\"0.13.0\"",
            queryProps: fullProps,
            schemaProps: #"{}"#
        )
        let resMissingSchemaSpace = try runBridge(
            args: ["categories", "--data", dataDir.path, "--spaces-bin", missingSchemaSpaceStub.path, "--allow", "s1:expense", "--format", "json"],
            isolatedHome: homeDir
        )
        XCTAssertEqual(resMissingSchemaSpace.exitCode, 15, "0.13.0 schema tool missing space param must fail with incompatible_version (15), got \(resMissingSchemaSpace.exitCode): \(resMissingSchemaSpace.stdout)")
        XCTAssertTrue(resMissingSchemaSpace.stdout.contains("space"))

        // 4e. 0.13.0 with wrong serverInfo.name must be rejected (exit 15)
        let wrongNameStub = try makeHandshakeStub(
            name: "stub-wrong-name",
            version: "\"0.13.0\"",
            queryProps: fullProps,
            serverName: "\"other-server\""
        )
        let resWrongName = try runBridge(
            args: ["categories", "--data", dataDir.path, "--spaces-bin", wrongNameStub.path, "--allow", "s1:expense", "--format", "json"],
            isolatedHome: homeDir
        )
        XCTAssertEqual(resWrongName.exitCode, 15, "Wrong serverInfo.name must fail with incompatible_version (15)")

        // 4f. 0.13.0 write-confirm when entity_write is declared readOnlyHint=True must be rejected (exit 15)
        let writeDataDir = try makeTempDir(prefix: "fix4-write-data")
        _ = try writeFixture(["format": 1, "seq": 1, "spaces": []], to: writeDataDir)
        let dummyProposal = homeDir.appendingPathComponent("dummy-proposal.json")
        try Data("{}".utf8).write(to: dummyProposal)
        let readOnlyWriteStub = try makeHandshakeStub(
            name: "stub-ro-write-013",
            version: "\"0.13.0\"",
            queryProps: fullProps,
            extraTools: #"{"name": "entity_write", "annotations": {"readOnlyHint": True}, "inputSchema": {"type": "object", "properties": {"space": {}, "id": {}, "values": {}}}}"#
        )
        let resROWrite = try runBridge(
            args: [
                "write-confirm",
                "--data", writeDataDir.path,
                "--spaces-bin", readOnlyWriteStub.path,
                "--proposal", dummyProposal.path,
                "--allow", "s1:expense",
                "--confirm",
                "--exclusive-test-copy",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(resROWrite.exitCode, 15, "0.13.0 entity_write with readOnlyHint=true must fail with incompatible_version (15), got \(resROWrite.exitCode): \(resROWrite.stdout)")

        // 4g. 0.13.0 write-confirm when entity_write is missing any of space/id/values must be rejected (exit 15)
        let incompleteWriteCases: [(label: String, missingKey: String, props: String)] = [
            ("missing-space", "space", #"{"id": {}, "values": {}}"#),
            ("missing-id", "id", #"{"space": {}, "values": {}}"#),
            ("missing-values", "values", #"{"space": {}, "id": {}}"#),
        ]
        for item in incompleteWriteCases {
            let stub = try makeHandshakeStub(
                name: "stub-write-\(item.label)",
                version: "\"0.13.0\"",
                queryProps: fullProps,
                extraTools: "{\"name\": \"entity_write\", \"annotations\": {\"readOnlyHint\": False}, \"inputSchema\": {\"type\": \"object\", \"properties\": \(item.props)}}"
            )
            let res = try runBridge(
                args: [
                    "write-confirm",
                    "--data", writeDataDir.path,
                    "--spaces-bin", stub.path,
                    "--proposal", dummyProposal.path,
                    "--allow", "s1:expense",
                    "--confirm",
                    "--exclusive-test-copy",
                    "--format", "json"
                ],
                isolatedHome: homeDir
            )
            XCTAssertEqual(res.exitCode, 15, "entity_write \(item.label) must fail with incompatible_version (15), got \(res.exitCode): \(res.stdout)")
            XCTAssertTrue(res.stdout.contains(item.missingKey), "Error output should mention missing entity_write param \(item.missingKey)")
        }
    }

    func testFix5_errorClassification_fetchEntityByIdCases_andHeavyStderrDrain() throws {
        let dataDir = try makeTempDir(prefix: "fix5-err-data")
        let homeDir = try makeTempDir(prefix: "fix5-err-home")
        let binDir = try makeTempDir(prefix: "fix5-err-bin")

        let stubScript = """
        #!/usr/bin/python3
        import json, sys

        # Emit >128 KB to stderr on startup to prove async readabilityHandler drains stderr without pipe deadlock
        sys.stderr.write("diagnostic-noise-" * 8192 + "\\n")
        sys.stderr.flush()

        for line in sys.stdin:
            line = line.strip()
            if not line: continue
            msg = json.loads(line)
            if "id" not in msg: continue
            mid, method = msg["id"], msg["method"]
            if method == "initialize":
                res = {"protocolVersion": "2025-06-18", "capabilities": {"tools": {}}, "serverInfo": {"name": "spaces", "version": "0.8.0"}}
            elif method == "tools/list":
                res = {"tools": [
                    {"name": "schema", "annotations": {"readOnlyHint": True}, "inputSchema": {"type": "object", "properties": {"space": {}}}},
                    {"name": "query", "annotations": {"readOnlyHint": True}, "inputSchema": {"type": "object", "properties": {"space": {}, "type": {}, "id": {}, "limit": {}, "offset": {}, "sort": {}}}},
                ]}
            elif method == "tools/call":
                name = msg["params"]["name"]
                args = msg["params"].get("arguments", {})
                if name == "schema":
                    sc = {"id": "s1", "name": "Demo", "types": [{"key": "expense", "name": "支出", "count": 1, "props": [], "flow": [{"name": "待核", "phase": "todo"}, {"name": "已核", "phase": "done"}]}]}
                    res = {"isError": False, "content": [{"type": "text", "text": json.dumps(sc)}], "structuredContent": sc}
                elif name == "query":
                    eid = args.get("id", "")
                    if eid == "missing_phase_title":
                        res = {"isError": True, "content": [{"type": "text", "text": "没有记录：找不到包含「阶段」字样的条目"}]}
                    elif eid == "empty_list":
                        sc = {"total": 0, "entities": []}
                        res = {"isError": False, "content": [{"type": "text", "text": json.dumps(sc)}], "structuredContent": sc}
                    elif eid == "malformed_resp":
                        sc = {"unexpected": True}
                        res = {"isError": False, "content": [{"type": "text", "text": json.dumps(sc)}], "structuredContent": sc}
                    elif eid == "duplicate_id":
                        sc = {"total": 2, "entities": [
                            {"id": "duplicate_id", "type": "expense", "title": "A", "status": "已核", "phase": "done", "values": {}},
                            {"id": "duplicate_id", "type": "expense", "title": "B", "status": "已核", "phase": "done", "values": {}}
                        ]}
                        res = {"isError": False, "content": [{"type": "text", "text": json.dumps(sc)}], "structuredContent": sc}
                    else:
                        sc = {"total": 0, "entities": []}
                        res = {"isError": False, "content": [{"type": "text", "text": json.dumps(sc)}], "structuredContent": sc}
                else:
                    res = {}
            else:
                res = {}
            sys.stdout.write(json.dumps({"jsonrpc": "2.0", "id": mid, "result": res}) + "\\n")
            sys.stdout.flush()
        """
        let stubBin = try makeExecutableScript(in: binDir, name: "spaces-err-stub", body: stubScript)

        // 5a. Not-found message containing "阶段" must classify as not_found (16), NOT invalid_schema (10)
        let nfPhase = try runBridge(
            args: ["lookup", "--data", dataDir.path, "--spaces-bin", stubBin.path, "--space", "s1", "--category", "expense", "--id", "missing_phase_title", "--allow", "s1:expense", "--format", "json"],
            isolatedHome: homeDir
        )
        XCTAssertEqual(nfPhase.exitCode, 16, "Not-found containing 阶段 must be not_found (16), got \(nfPhase.exitCode): \(nfPhase.stdout)")

        // 5b. Empty entities array -> not_found (16)
        let nfEmpty = try runBridge(
            args: ["lookup", "--data", dataDir.path, "--spaces-bin", stubBin.path, "--space", "s1", "--category", "expense", "--id", "empty_list", "--allow", "s1:expense", "--format", "json"],
            isolatedHome: homeDir
        )
        XCTAssertEqual(nfEmpty.exitCode, 16)

        // 5c. Malformed query response -> backend_error (17)
        let badStruct = try runBridge(
            args: ["lookup", "--data", dataDir.path, "--spaces-bin", stubBin.path, "--space", "s1", "--category", "expense", "--id", "malformed_resp", "--allow", "s1:expense", "--format", "json"],
            isolatedHome: homeDir
        )
        XCTAssertEqual(badStruct.exitCode, 17, "Malformed lookup response must be backend_error (17), got \(badStruct.exitCode): \(badStruct.stdout)")

        // 5d. >1 entities for single ID -> snapshot_unstable (14)
        let dupId = try runBridge(
            args: ["lookup", "--data", dataDir.path, "--spaces-bin", stubBin.path, "--space", "s1", "--category", "expense", "--id", "duplicate_id", "--allow", "s1:expense", "--format", "json"],
            isolatedHome: homeDir
        )
        XCTAssertEqual(dupId.exitCode, 14, "Duplicate ID results must be snapshot_unstable (14), got \(dupId.exitCode): \(dupId.stdout)")
    }

    func testFix6_textPaginationOutOfRange_emptyCategory_andInvalidClock() throws {
        let dataDir = try makeTempDir(prefix: "fix6-page-data")
        let homeDir = try makeTempDir(prefix: "fix6-page-home")

        let fixture: [String: Any] = [
            "format": 1,
            "seq": 3,
            "spaces": [[
                "id": "s1",
                "name": "分页测试",
                "types": [
                    [
                        "key": "expense",
                        "name": "支出",
                        "props": [],
                        "flow": [["name": "待核", "phase": "todo"], ["name": "已核", "phase": "done"]]
                    ],
                    [
                        "key": "empty_cat",
                        "name": "空分类",
                        "props": [],
                        "flow": [["name": "待核", "phase": "todo"], ["name": "已核", "phase": "done"]]
                    ]
                ],
                "entities": [
                    ["id": "e1", "type": "expense", "title": "第一条", "status": "已核", "values": [:] as [String: Any], "created": "2026-12-26T04:01:00Z", "updated": "2026-12-26T04:01:00Z"],
                    ["id": "e2", "type": "expense", "title": "第二条", "status": "已核", "values": [:] as [String: Any], "created": "2026-12-26T04:02:00Z", "updated": "2026-12-26T04:02:00Z"],
                    ["id": "e3", "type": "expense", "title": "第三条", "status": "已核", "values": [:] as [String: Any], "created": "2026-12-26T04:03:00Z", "updated": "2026-12-26T04:03:00Z"]
                ]
            ]]
        ]
        _ = try writeFixture(fixture, to: dataDir)

        // 6a. Page 2 of 2 with page-size 2 -> global index starts at [3] and header shows 第 2 / 2 页
        let page2 = try runBridge(
            args: [
                "preview",
                "--data", dataDir.path,
                "--spaces-bin", Self.defaultSpacesBinary,
                "--space", "s1",
                "--category", "expense",
                "--allow", "s1:expense",
                "--page-size", "2",
                "--page", "2",
                "--format", "text"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(page2.exitCode, 0)
        XCTAssertTrue(page2.stdout.contains("第 2 / 2 页"))
        XCTAssertTrue(page2.stdout.contains("[3] 标题：第三条"))

        // 6b. Out-of-range page (page 5 on 2-page category) shows explicit out-of-range message, NOT empty-category message
        let outOfRange = try runBridge(
            args: [
                "preview",
                "--data", dataDir.path,
                "--spaces-bin", Self.defaultSpacesBinary,
                "--space", "s1",
                "--category", "expense",
                "--allow", "s1:expense",
                "--page-size", "2",
                "--page", "5",
                "--format", "text"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(outOfRange.exitCode, 0)
        XCTAssertTrue(outOfRange.stdout.contains("第 5 / 2 页"))
        XCTAssertTrue(outOfRange.stdout.contains("页码越界"))
        XCTAssertFalse(outOfRange.stdout.contains("该分类当前无条目"))

        // 6c. Truly empty category (total == 0) shows empty-category message
        let emptyCat = try runBridge(
            args: [
                "preview",
                "--data", dataDir.path,
                "--spaces-bin", Self.defaultSpacesBinary,
                "--space", "s1",
                "--category", "empty_cat",
                "--allow", "s1:empty_cat",
                "--format", "text"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(emptyCat.exitCode, 0)
        XCTAssertTrue(emptyCat.stdout.contains("（该分类当前无条目）"))

        // 6d. Invalid --clock format returns invalid_arguments (exit 2)
        let badClock = try runBridge(
            args: [
                "categories",
                "--data", dataDir.path,
                "--spaces-bin", Self.defaultSpacesBinary,
                "--allow", "s1:expense",
                "--clock", "not-an-iso8601-date",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(badClock.exitCode, 2)
        XCTAssertTrue(badClock.stdout.contains("invalid_arguments"))
    }

    private func makeCategoryStub(
        in dir: URL,
        name: String,
        version: String = "0.13.0",
        spaceName: String,
        categoryName: String,
        count: Int
    ) throws -> URL {
        let script = """
        #!/usr/bin/python3
        import json, sys
        for line in sys.stdin:
            line = line.strip()
            if not line: continue
            msg = json.loads(line)
            if "id" not in msg: continue
            mid, method = msg["id"], msg["method"]
            if method == "initialize":
                res = {"protocolVersion": "2025-06-18", "capabilities": {"tools": {}}, "serverInfo": {"name": "spaces", "version": "\(version)"}}
            elif method == "tools/list":
                res = {"tools": [
                    {"name": "schema", "annotations": {"readOnlyHint": True}, "inputSchema": {"type": "object", "properties": {"space": {}}}},
                    {"name": "query", "annotations": {"readOnlyHint": True}, "inputSchema": {"type": "object", "properties": {"space": {}, "type": {}, "id": {}, "limit": {}, "offset": {}, "sort": {}}}}
                ]}
            elif method == "tools/call":
                sc = {"id": "s1", "name": "\(spaceName)", "types": [{"key": "expense", "name": "\(categoryName)", "count": \(count), "props": [], "flow": [{"name": "a", "phase": "todo"}, {"name": "b", "phase": "done"}]}]}
                res = {"isError": False, "content": [{"type": "text", "text": json.dumps(sc)}], "structuredContent": sc}
            else:
                res = {}
            sys.stdout.write(json.dumps({"jsonrpc": "2.0", "id": mid, "result": res}) + "\\n")
            sys.stdout.flush()
        """
        return try makeExecutableScript(in: dir, name: name, body: script)
    }

    // MARK: - Spaces 0.13.0 Auto-Discovery & Precedence Tests

    func testCompat013_cliAutoDiscoversInstalledSpacesAndHonorsPrecedence() throws {
        let dataDir = try makeTempDir(prefix: "compat013-auto-data")
        let homeDir = try makeTempDir(prefix: "compat013-auto-home")
        let binDir = try makeTempDir(prefix: "compat013-auto-bin")

        let fixture: [String: Any] = [
            "format": 1,
            "seq": 2,
            "spaces": [[
                "id": "s1",
                "name": "合成账本",
                "types": [[
                    "key": "expense",
                    "name": "支出",
                    "props": [["key": "amount", "name": "金额", "kind": "number"]],
                    "flow": [["name": "待核", "phase": "todo"], ["name": "已核", "phase": "done"]]
                ]],
                "entities": [[
                    "id": "e1",
                    "type": "expense",
                    "title": "自动发现测试",
                    "status": "已核",
                    "values": ["amount": 42],
                    "created": "2026-12-26T04:01:00Z",
                    "updated": "2026-12-26T04:01:00Z"
                ]]
            ]]
        ]
        let (fileURL, beforeHash) = try writeFixture(fixture, to: dataDir)

        // 1. Omitting --spaces-bin with isolated HOME still auto-discovers real installed Spaces (>= 0.8.0) via realUserHomeDirectory
        let autoRes = try runBridge(
            args: [
                "categories",
                "--data", dataDir.path,
                "--allow", "s1:expense",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(autoRes.exitCode, 0, "CLI must auto-discover installed Spaces binary without --spaces-bin, got \(autoRes.exitCode): \(autoRes.stdout) \(autoRes.stderr)")
        let autoJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(autoRes.stdout.utf8)) as? [String: Any])
        let cats = try XCTUnwrap(autoJSON["categories"] as? [[String: Any]])
        XCTAssertEqual(cats.count, 1)
        XCTAssertEqual(cats[0]["count"] as? Int, 1)
        XCTAssertEqual(sha256Hex(try Data(contentsOf: fileURL)), beforeHash)

        // 2. PERSONA_SPACES_BIN overrides auto-discovery
        let envStub = try makeCategoryStub(
            in: binDir,
            name: "env-stub",
            spaceName: "FromEnvBin",
            categoryName: "环境指定分类",
            count: 7
        )
        let envRes = try runBridge(
            args: [
                "categories",
                "--data", dataDir.path,
                "--allow", "s1:expense",
                "--format", "json"
            ],
            isolatedHome: homeDir,
            extraEnv: ["PERSONA_SPACES_BIN": envStub.path]
        )
        XCTAssertEqual(envRes.exitCode, 0, "PERSONA_SPACES_BIN override failed: \(envRes.stdout)")
        XCTAssertTrue(envRes.stdout.contains("环境指定分类"), "Expected PERSONA_SPACES_BIN stub output")

        // 3. Explicit --spaces-bin overrides PERSONA_SPACES_BIN
        let cliStub = try makeCategoryStub(
            in: binDir,
            name: "cli-stub",
            spaceName: "FromCliBin",
            categoryName: "命令行指定分类",
            count: 9
        )
        let cliRes = try runBridge(
            args: [
                "categories",
                "--data", dataDir.path,
                "--spaces-bin", cliStub.path,
                "--allow", "s1:expense",
                "--format", "json"
            ],
            isolatedHome: homeDir,
            extraEnv: ["PERSONA_SPACES_BIN": envStub.path]
        )
        XCTAssertEqual(cliRes.exitCode, 0, "Explicit --spaces-bin override failed: \(cliRes.stdout)")
        XCTAssertTrue(cliRes.stdout.contains("命令行指定分类"), "Expected --spaces-bin to override PERSONA_SPACES_BIN")

        // 4. Leading `~` in --spaces-bin expands against realUserHomeDirectory(), NOT isolated $HOME
        let homeBin = homeDir.appendingPathComponent("tilde-isolated-only-stub")
        _ = try makeCategoryStub(
            in: homeDir,
            name: "tilde-isolated-only-stub",
            spaceName: "ShouldNotBeUsed",
            categoryName: "不应命中隔离HOME",
            count: 1
        )
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: homeBin.path))
        let tildeRes = try runBridge(
            args: [
                "categories",
                "--data", dataDir.path,
                "--spaces-bin", "~/tilde-isolated-only-stub",
                "--allow", "s1:expense",
                "--format", "json"
            ],
            isolatedHome: homeDir
        )
        XCTAssertEqual(tildeRes.exitCode, 17, "Leading ~ must resolve against real OS home (where file does not exist), not isolated $HOME; got \(tildeRes.exitCode): \(tildeRes.stdout)")
        let tildeJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(tildeRes.stdout.utf8)) as? [String: Any])
        let tildeDetail = try XCTUnwrap((tildeJSON["error"] as? [String: Any])?["detail"] as? String)
        XCTAssertEqual(tildeDetail, "<HOME>/tilde-isolated-only-stub", "Expected redacted real-home path in error detail: \(tildeRes.stdout)")
    }

    func testCompat013_autoDiscoverySelectsHighestSemVerAndIgnoresInvalidOrEmpty() throws {
        let root = try makeTempDir(prefix: "compat013-semver-root")
        let fm = FileManager.default

        func createCandidate(dirName: String, executable: Bool = true, binaryAsDirectory: Bool = false) throws -> URL {
            let binDir = root.appendingPathComponent(dirName, isDirectory: true)
                .appendingPathComponent("bin", isDirectory: true)
            try fm.createDirectory(at: binDir, withIntermediateDirectories: true)
            let binURL = binDir.appendingPathComponent("spaces-darwin-arm64")
            if binaryAsDirectory {
                try fm.createDirectory(at: binURL, withIntermediateDirectories: true)
            } else {
                try Data("#!/bin/sh\nexit 0\n".utf8).write(to: binURL)
                try fm.setAttributes([.posixPermissions: executable ? 0o755 : 0o644], ofItemAtPath: binURL.path)
            }
            return binURL
        }

        // Empty root fails explicitly with backend_error (exit 17)
        XCTAssertThrowsError(try SpacesMCPClient.resolveDefaultSpacesBinaryPath(inInstalledSpacesRoot: root)) { err in
            guard let bridgeErr = err as? BridgeError else {
                XCTFail("Expected BridgeError, got \(err)")
                return
            }
            XCTAssertEqual(bridgeErr.code, .backendError)
            XCTAssertEqual(bridgeErr.code.exitCode, 17)
        }

        // Missing root fails explicitly
        let missingRoot = root.appendingPathComponent("does-not-exist", isDirectory: true)
        XCTAssertThrowsError(try SpacesMCPClient.resolveDefaultSpacesBinaryPath(inInstalledSpacesRoot: missingRoot)) { err in
            XCTAssertEqual((err as? BridgeError)?.code, .backendError)
        }

        // Populate multiple valid & invalid candidates:
        // Note: "0.8.0" > "0.13.0" lexicographically, so numeric SemVer comparison is essential!
        _ = try createCandidate(dirName: "0.8.0", executable: true)
        _ = try createCandidate(dirName: "0.10.0", executable: true)
        let expected013 = try createCandidate(dirName: "0.13.0", executable: true)
        // Higher-looking invalid/non-executable/non-regular entries must all be ignored:
        _ = try createCandidate(dirName: "0.14.0", executable: false)
        _ = try createCandidate(dirName: "0.15.0", binaryAsDirectory: true)
        let fifoBinDir = root.appendingPathComponent("0.16.0/bin", isDirectory: true)
        try fm.createDirectory(at: fifoBinDir, withIntermediateDirectories: true)
        let fifoPath = fifoBinDir.appendingPathComponent("spaces-darwin-arm64").path
        XCTAssertEqual(mkfifo(fifoPath, 0o755), 0, "mkfifo should succeed for non-regular file test")
        _ = try createCandidate(dirName: "latest", executable: true)
        _ = try createCandidate(dirName: "v9.9.9", executable: true)
        _ = try createCandidate(dirName: "0.99", executable: true)
        _ = try createCandidate(dirName: "0.99.0-beta.1", executable: true)
        _ = try createCandidate(dirName: "0.09.0", executable: true)
        try fm.createDirectory(at: root.appendingPathComponent("0.20.0", isDirectory: true), withIntermediateDirectories: true)
        try Data("not a dir".utf8).write(to: root.appendingPathComponent("0.30.0"))

        let resolved = try SpacesMCPClient.resolveDefaultSpacesBinaryPath(inInstalledSpacesRoot: root)
        XCTAssertEqual(
            URL(fileURLWithPath: resolved).resolvingSymlinksInPath().path,
            expected013.resolvingSymlinksInPath().path,
            "Auto-discovery must select highest valid executable regular SemVer 0.13.0 (ignoring FIFO 0.16.0)"
        )

        // Precedence with environment dictionary: PERSONA_SPACES_BIN wins and expands ~ against realUserHomeDirectory
        let fromEnv = try SpacesMCPClient.resolveDefaultSpacesBinaryPath(environment: [
            "PERSONA_SPACES_BIN": "/custom/spaces-bin"
        ])
        XCTAssertEqual(fromEnv, "/custom/spaces-bin")

        let fromTildeEnv = try SpacesMCPClient.resolveDefaultSpacesBinaryPath(environment: [
            "HOME": root.path,
            "PERSONA_SPACES_BIN": "~/custom/spaces-bin"
        ])
        let realHome = SpacesMCPClient.realUserHomeDirectory()
        let expectedTildePath = (realHome.hasSuffix("/") ? String(realHome.dropLast()) : realHome) + "/custom/spaces-bin"
        XCTAssertEqual(fromTildeEnv, expectedTildePath)
    }
}

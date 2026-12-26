import Foundation
import CryptoKit
import XCTest

final class BridgeCLITests: XCTestCase {
    private static let defaultSpacesBinary = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".persona/extensions/installed/spaces/0.8.0/bin/spaces-darwin-arm64")
        .path

    private func bridgeBinaryURL() throws -> URL {
        // Locate compiled pa-bridge executable next to the test bundle
        let bundleURL = Bundle(for: type(of: self)).bundleURL
        let buildDir = bundleURL.deletingLastPathComponent()
        let direct = buildDir.appendingPathComponent("pa-bridge")
        if FileManager.default.isExecutableFile(atPath: direct.path) {
            return direct
        }
        throw XCTSkip("pa-bridge binary not found at \(direct.path)")
    }

    private struct CLIResult {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    private func runBridge(
        args: [String],
        isolatedHome: URL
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
                    {"name": "schema", "annotations": {"readOnlyHint": True}},
                    {"name": "query", "annotations": {"readOnlyHint": True}},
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
                    {"name": "schema", "annotations": {"readOnlyHint": True}},
                    {"name": "query", "annotations": {"readOnlyHint": True}},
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
                res = {"tools": [{"name": "query", "annotations": {"readOnlyHint": True}}]}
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
                    {"name": "schema", "annotations": {"readOnlyHint": True}},
                    {"name": "query", "annotations": {"readOnlyHint": True}},
                ]}
            elif method == "tools/call":
                res = {"isError": True, "content": [{"type": "text", "text": "schema permission denied: 无 schema 权限"}]}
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

        // Human-readable text UI format works and shows Chinese snapshot & provenance markers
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
        let realPersonaData = FileManager.default.homeDirectoryForCurrentUser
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
}

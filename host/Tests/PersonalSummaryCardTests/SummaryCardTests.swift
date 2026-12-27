import Foundation
import CryptoKit
import XCTest
import PersonalSummaryCard

final class FakeSummarySource: SummarySource, @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [FetchOutcome]

    init(_ outcomes: [FetchOutcome]) {
        self.queue = outcomes
    }

    func fetch(config: SummaryCardConfig, childHome: String) -> FetchOutcome {
        lock.lock()
        defer { lock.unlock() }
        guard !queue.isEmpty else { return .unavailable }
        return queue.removeFirst()
    }
}

final class SummaryCardTests: XCTestCase {
    private let baseConfig: [String: String] = [
        "bridge_path": "/tmp/pa23-test-bridge",
        "data_dir": "/tmp/pa23-test-data",
        "allow": "s1:expense",
        "clock": "2026-12-26T04:34:00Z"
    ]

    private let expense = CategorySummary(spaceId: "s1", categoryKey: "expense", categoryName: "支出", count: 2)
    private let secret = CategorySummary(spaceId: "s1", categoryKey: "secret", categoryName: "隐私备忘", count: 1)
    private let observedAt = "2026-12-26T04:34:00Z"

    private func snapshot(_ categories: [CategorySummary]) -> SummarySnapshot {
        SummarySnapshot(categories: categories, observedAt: observedAt)
    }

    private func makeService(_ outcomes: [FetchOutcome], config: [String: String]? = nil) -> SummaryService {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("pa23-unit-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: temp) }
        return SummaryService(
            rawConfig: config ?? baseConfig,
            extensionDataDir: temp.path,
            source: FakeSummarySource(outcomes)
        )
    }

    private func allItems(_ view: JSONValue) -> [JSONValue] {
        var items: [JSONValue] = []
        for section in view["sections"]?.arrayValue ?? [] {
            items.append(contentsOf: section["items"]?.arrayValue ?? [])
        }
        return items
    }

    private func viewText(_ view: JSONValue) -> String {
        var parts: [String] = []
        if let title = view["title"]?.stringValue { parts.append(title) }
        for section in view["sections"]?.arrayValue ?? [] {
            if let title = section["title"]?.stringValue { parts.append(title) }
            for item in section["items"]?.arrayValue ?? [] {
                parts.append(item["text"]?.stringValue ?? "")
                parts.append(item["title"]?.stringValue ?? "")
                parts.append(item["subtitle"]?.stringValue ?? "")
                parts.append(item["value"]?.stringValue ?? "")
                parts.append(item["detail"]?.stringValue ?? "")
                for stat in item["stats"]?.arrayValue ?? [] {
                    parts.append(stat["label"]?.stringValue ?? "")
                    parts.append(stat["value"]?.stringValue ?? "")
                    parts.append(stat["detail"]?.stringValue ?? "")
                }
            }
        }
        return parts.joined(separator: " | ")
    }

    private func displayedValues(_ view: JSONValue) -> [String] {
        var values: [String] = []
        for item in allItems(view) {
            if let value = item["value"]?.stringValue { values.append(value) }
            for stat in item["stats"]?.arrayValue ?? [] {
                if let value = stat["value"]?.stringValue { values.append(value) }
            }
        }
        return values
    }

    // Slice 1 (AC1): a synthetic category with two records shows 2 and the observation time.
    func testAC1_freshSnapshotShowsCountAndTimeOnCardAndPage() {
        let service = makeService([.snapshot(snapshot([expense])), .snapshot(snapshot([expense]))])
        let card = service.render(contribution: "summary-card")
        XCTAssertEqual(displayedValues(card), ["2"], "card must show the authorized count")
        XCTAssertTrue(viewText(card).contains("支出"), "card must name the authorized category")
        XCTAssertTrue(viewText(card).contains(observedAt), "card must show observation time")

        let page = service.render(contribution: "summary")
        XCTAssertEqual(displayedValues(page), ["2"], "page must show the authorized count")
        XCTAssertTrue(viewText(page).contains(observedAt), "page must show observation time")
    }

    // Slice 2 (AC2): when the source disconnects, the old value with its old observation time is shown.
    func testAC2_disconnectedShowsOldValueAndOldTime() {
        let service = makeService([
            .snapshot(snapshot([expense])),
            .unavailable,
            .unavailable
        ])
        _ = service.render(contribution: "summary-card")

        let card = service.render(contribution: "summary-card")
        XCTAssertEqual(displayedValues(card), ["2"], "card must show the cached old count when unavailable")
        XCTAssertTrue(viewText(card).contains(observedAt), "card must show the old observation time")
        XCTAssertTrue(viewText(card).contains("暂不可用"), "card must mark the data unavailable/stale")

        let page = service.render(contribution: "summary")
        XCTAssertEqual(displayedValues(page), ["2"], "page must show the cached old count when unavailable")
        XCTAssertTrue(viewText(page).contains(observedAt), "page must show the old observation time")
        XCTAssertTrue(viewText(page).contains("暂不可用"), "page must mark the data unavailable/stale")
    }

    // Slice 3 (AC2 red-light): permission revoked after a cached summary must clear the cache and show no number.
    func testAC2_permissionRevokedAfterCachedSummaryShowsNoNumber() {
        let service = makeService([
            .snapshot(snapshot([expense])),
            .permissionDenied,
            .permissionDenied,
            .unavailable
        ])
        _ = service.render(contribution: "summary-card")
        XCTAssertTrue(service.hasCachedSummary)

        let card = service.render(contribution: "summary-card")
        XCTAssertEqual(displayedValues(card), [], "denied card must show no count")
        XCTAssertFalse(viewText(card).contains("支出"), "denied card must not show the category summary")
        XCTAssertFalse(viewText(card).contains(observedAt), "denied card must not show the old summary time")
        XCTAssertTrue(viewText(card).contains("未授权"), "denied card must explain the permission state")
        XCTAssertFalse(service.hasCachedSummary, "permission denial must clear the cached summary")

        let page = service.render(contribution: "summary")
        XCTAssertEqual(displayedValues(page), [], "denied page must show no count")
        XCTAssertFalse(viewText(page).contains("支出"), "denied page must not show the category summary")
        XCTAssertFalse(viewText(page).contains(observedAt), "denied page must not show the old summary time")
        XCTAssertTrue(viewText(page).contains("未授权"), "denied page must explain the permission state")

        let unavailableAfterDenial = service.render(contribution: "summary-card")
        XCTAssertEqual(displayedValues(unavailableAfterDenial), [], "no stale value may return after a denial")
        XCTAssertTrue(viewText(unavailableAfterDenial).contains("暂不可用"))
    }

    // Slice 3b (AC2): unavailable without a cached summary and empty permissions show no number.
    func testAC2_unavailableWithoutCacheAndEmptyPermissionsShowNoNumber() {
        let unavailableService = makeService([.unavailable, .unavailable])
        let card = unavailableService.render(contribution: "summary-card")
        XCTAssertEqual(displayedValues(card), [])
        XCTAssertTrue(viewText(card).contains("暂不可用"))
        let page = unavailableService.render(contribution: "summary")
        XCTAssertEqual(displayedValues(page), [])
        XCTAssertTrue(viewText(page).contains("暂不可用"))

        var noPermissionConfig = baseConfig
        noPermissionConfig["allow"] = "   "
        let deniedService = makeService([.snapshot(snapshot([expense]))], config: noPermissionConfig)
        let deniedCard = deniedService.render(contribution: "summary-card")
        XCTAssertEqual(displayedValues(deniedCard), [])
        XCTAssertTrue(viewText(deniedCard).contains("未授权"))
        let deniedPage = deniedService.render(contribution: "summary")
        XCTAssertEqual(displayedValues(deniedPage), [])
        XCTAssertTrue(viewText(deniedPage).contains("未授权"))
    }

    // Slice 4 (AC1): only categories allowed in configuration may appear, even if the source returns more.
    func testAC1_unpermittedCategoryFromSourceIsFilteredOut() {
        let service = makeService([
            .snapshot(snapshot([expense, secret])),
            .snapshot(snapshot([expense, secret]))
        ])
        let card = service.render(contribution: "summary-card")
        XCTAssertEqual(displayedValues(card), ["2"], "only the permitted category count may appear")
        XCTAssertFalse(viewText(card).contains("隐私备忘"), "unpermitted category must never appear on the card")

        let page = service.render(contribution: "summary")
        XCTAssertEqual(displayedValues(page), ["2"], "only the permitted category count may appear")
        XCTAssertFalse(viewText(page).contains("隐私备忘"), "unpermitted category must never appear on the page")
        XCTAssertFalse(viewText(page).contains("secret"), "unpermitted category key must never appear on the page")
    }

    // Slice 5: real bridge CLI against a synthetic isolated fixture (no host, no ~/.persona data).
    func testBridgeSummarySource_realBridgeSyntheticDataGoodDeniedDisconnected() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let bridgePath = ProcessInfo.processInfo.environment["PA_BRIDGE_BIN"]
            ?? root.appendingPathComponent("bridge/.build/release/pa-bridge").path
        let spacesSource = ProcessInfo.processInfo.environment["PA_SPACES_BIN"]
            ?? (NSHomeDirectory() + "/.persona/extensions/installed/spaces/0.8.0/bin/spaces-darwin-arm64")
        guard FileManager.default.isExecutableFile(atPath: bridgePath) else {
            XCTFail("pa-bridge binary not found at \(bridgePath)")
            return
        }
        guard FileManager.default.isExecutableFile(atPath: spacesSource) else {
            XCTFail("Spaces binary not found at \(spacesSource)")
            return
        }

        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("pa23-bridge-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: temp) }
        let dataDir = temp.appendingPathComponent("data", isDirectory: true)
        let toolsDir = temp.appendingPathComponent("tools", isDirectory: true)
        let extData = temp.appendingPathComponent("ext-data", isDirectory: true)
        try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: toolsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: extData, withIntermediateDirectories: true)

        let spacesBin = toolsDir.appendingPathComponent("spaces-darwin-arm64")
        try FileManager.default.copyItem(atPath: spacesSource, toPath: spacesBin.path)

        let fixture: [String: Any] = [
            "format": 1,
            "seq": 10,
            "spaces": [[
                "id": "s1",
                "name": "合成账本",
                "types": [
                    [
                        "key": "expense",
                        "name": "支出",
                        "props": [["key": "amount", "name": "金额", "kind": "number"]],
                        "flow": [["name": "待核", "phase": "todo"], ["name": "已核", "phase": "done"]]
                    ],
                    [
                        "key": "secret",
                        "name": "隐私备忘",
                        "props": [["key": "body", "name": "内容", "kind": "text"]],
                        "flow": [["name": "草稿", "phase": "todo"], ["name": "完成", "phase": "done"]]
                    ]
                ],
                "entities": [
                    [
                        "id": "e2", "type": "expense", "title": "午饭", "status": "已核",
                        "values": ["amount": 286],
                        "created": "2026-12-26T04:34:00Z", "updated": "2026-12-26T04:34:00Z"
                    ],
                    [
                        "id": "e3", "type": "expense", "title": "午饭", "status": "已核",
                        "values": ["amount": 120],
                        "created": "2026-12-26T04:35:00Z", "updated": "2026-12-26T04:35:00Z"
                    ],
                    [
                        "id": "e9", "type": "secret", "title": "无关分类绝密标题", "status": "完成",
                        "values": ["body": "DO_NOT_LEAK"],
                        "created": "2026-12-26T04:36:00Z", "updated": "2026-12-26T04:36:00Z"
                    ]
                ]
            ]]
        ]
        let fixtureFile = dataDir.appendingPathComponent("spaces.json")
        try JSONSerialization.data(withJSONObject: fixture, options: [.sortedKeys]).write(to: fixtureFile)
        let hashBefore = SHA256.hash(data: try Data(contentsOf: fixtureFile))
            .map { String(format: "%02x", $0) }.joined()

        let config: [String: String] = [
            "bridge_path": bridgePath,
            "spaces_bin": spacesBin.path,
            "data_dir": dataDir.path,
            "allow": "s1:expense",
            "clock": observedAt
        ]
        let service = SummaryService(
            rawConfig: config,
            extensionDataDir: extData.path,
            source: BridgeSummarySource()
        )

        let card = service.render(contribution: "summary-card")
        XCTAssertEqual(displayedValues(card), ["2"], "real bridge must return the synthetic count 2")
        XCTAssertTrue(viewText(card).contains("支出"))
        XCTAssertTrue(viewText(card).contains(observedAt))
        XCTAssertFalse(viewText(card).contains("隐私备忘"))
        XCTAssertFalse(viewText(card).contains("DO_NOT_LEAK"))

        let page = service.render(contribution: "summary")
        XCTAssertEqual(displayedValues(page), ["2"])
        XCTAssertFalse(viewText(page).contains("隐私备忘"))
        XCTAssertFalse(viewText(page).contains("secret"))

        let hashAfterGood = SHA256.hash(data: try Data(contentsOf: fixtureFile))
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hashBefore, hashAfterGood, "synthetic fixture must not change")

        // Permission denied after a cached summary (chmod 000 data source).
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: fixtureFile.path)
        let deniedCard = service.render(contribution: "summary-card")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fixtureFile.path)
        XCTAssertEqual(displayedValues(deniedCard), [], "permission denial must clear and hide the cached count")
        XCTAssertTrue(viewText(deniedCard).contains("未授权"))
        XCTAssertFalse(service.hasCachedSummary)

        // Disconnected after a cached summary (Spaces binary unavailable).
        let service2 = SummaryService(
            rawConfig: config,
            extensionDataDir: extData.path,
            source: BridgeSummarySource()
        )
        XCTAssertEqual(displayedValues(service2.render(contribution: "summary-card")), ["2"])
        let hiddenBin = toolsDir.appendingPathComponent("spaces-hidden")
        try FileManager.default.moveItem(at: spacesBin, to: hiddenBin)
        let staleCard = service2.render(contribution: "summary-card")
        try FileManager.default.moveItem(at: hiddenBin, to: spacesBin)
        XCTAssertEqual(displayedValues(staleCard), ["2"], "disconnect keeps the old value")
        XCTAssertTrue(viewText(staleCard).contains(observedAt), "disconnect shows the old observation time")
        XCTAssertTrue(viewText(staleCard).contains("暂不可用"))

        let hashFinal = SHA256.hash(data: try Data(contentsOf: fixtureFile))
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hashBefore, hashFinal, "synthetic fixture must be unchanged after all cases")
    }

    // Slice 6: extension protocol 1 runtime seam (real extension executable, no host).
    func testProtocolRuntime_initializeManifestRenderAndPermissionRevocation() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let extensionBin = ProcessInfo.processInfo.environment["PA_HOST_EXTENSION_BIN"]
            ?? root.appendingPathComponent("host/.build/debug/personal-summary-extension").path
        let bridgePath = ProcessInfo.processInfo.environment["PA_BRIDGE_BIN"]
            ?? root.appendingPathComponent("bridge/.build/release/pa-bridge").path
        let spacesSource = ProcessInfo.processInfo.environment["PA_SPACES_BIN"]
            ?? (NSHomeDirectory() + "/.persona/extensions/installed/spaces/0.8.0/bin/spaces-darwin-arm64")
        guard FileManager.default.isExecutableFile(atPath: extensionBin) else {
            XCTFail("extension executable not found at \(extensionBin); run swift build")
            return
        }
        guard FileManager.default.isExecutableFile(atPath: bridgePath) else {
            XCTFail("pa-bridge binary not found at \(bridgePath)")
            return
        }
        guard FileManager.default.isExecutableFile(atPath: spacesSource) else {
            XCTFail("Spaces binary not found at \(spacesSource)")
            return
        }

        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("pa23-proto-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: temp) }
        let dataDir = temp.appendingPathComponent("data", isDirectory: true)
        let toolsDir = temp.appendingPathComponent("tools", isDirectory: true)
        let extData = temp.appendingPathComponent("ext-data", isDirectory: true)
        for dir in [dataDir, toolsDir, extData] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let spacesBin = toolsDir.appendingPathComponent("spaces-darwin-arm64")
        try FileManager.default.copyItem(atPath: spacesSource, toPath: spacesBin.path)

        let fixture: [String: Any] = [
            "format": 1,
            "seq": 5,
            "spaces": [[
                "id": "s1",
                "name": "合成账本",
                "types": [[
                    "key": "expense",
                    "name": "支出",
                    "props": [["key": "amount", "name": "金额", "kind": "number"]],
                    "flow": [["name": "待核", "phase": "todo"], ["name": "已核", "phase": "done"]]
                ]],
                "entities": [
                    [
                        "id": "e2", "type": "expense", "title": "午饭", "status": "已核",
                        "values": ["amount": 286],
                        "created": "2026-12-26T04:34:00Z", "updated": "2026-12-26T04:34:00Z"
                    ],
                    [
                        "id": "e3", "type": "expense", "title": "晚饭", "status": "已核",
                        "values": ["amount": 120],
                        "created": "2026-12-26T04:35:00Z", "updated": "2026-12-26T04:35:00Z"
                    ]
                ]
            ]]
        ]
        let fixtureFile = dataDir.appendingPathComponent("spaces.json")
        try JSONSerialization.data(withJSONObject: fixture, options: [.sortedKeys]).write(to: fixtureFile)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: extensionBin)
        process.environment = [
            "PATH": "/usr/bin:/bin",
            "HOME": temp.path,
            "TMPDIR": temp.path,
            "PERSONA_EXTENSION_DIR": root.appendingPathComponent("host/extension").path,
            "PERSONA_EXTENSION_DATA": extData.path
        ]
        let inPipe = Pipe()
        let outPipe = Pipe()
        process.standardInput = inPipe
        process.standardOutput = outPipe
        process.standardError = Pipe()
        try process.run()

        func sendLine(_ object: [String: Any]) throws {
            let data = try JSONSerialization.data(withJSONObject: object)
            var line = data
            line.append(0x0A)
            inPipe.fileHandleForWriting.write(line)
        }
        let reader = LineReader(pipe: outPipe)
        func readResponse() throws -> [String: Any] {
            guard let line = reader.readLine() else {
                XCTFail("extension closed stdout unexpectedly")
                return [:]
            }
            let data = Data(line.utf8)
            return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        }

        let config: [String: String] = [
            "bridge_path": bridgePath,
            "spaces_bin": spacesBin.path,
            "data_dir": dataDir.path,
            "allow": "s1:expense",
            "clock": observedAt
        ]
        try sendLine([
            "id": 1, "method": "initialize",
            "params": [
                "protocol": 1,
                "config": config,
                "extension": ["id": "personal-summary", "data_dir": extData.path]
            ]
        ])
        let initResp = try readResponse()
        let initResult = initResp["result"] as? [String: Any] ?? [:]
        XCTAssertEqual(initResult["protocol"] as? Int, 1)
        XCTAssertEqual(initResult["id"] as? String, "personal-summary")
        XCTAssertEqual(initResult["version"] as? String, "0.1.0")

        try sendLine(["id": 2, "method": "ping", "params": [:]])
        XCTAssertNotNil(try readResponse()["result"] as? [String: Any])

        try sendLine(["id": 3, "method": "manifest", "params": [:]])
        let manifest = try readResponse()["result"] as? [String: Any] ?? [:]
        XCTAssertEqual(manifest["id"] as? String, "personal-summary")
        let contributes = manifest["contributes"] as? [String: Any] ?? [:]
        let ui = contributes["ui"] as? [[String: Any]] ?? []
        XCTAssertTrue(ui.contains { ($0["id"] as? String) == "summary-card" && ($0["placement"] as? String) == "overview_card" && ($0["opens"] as? String) == "summary" })
        XCTAssertTrue(ui.contains { ($0["id"] as? String) == "summary" && ($0["placement"] as? String) == "nav_page" })

        try sendLine([
            "id": 4, "method": "ui.render",
            "params": ["contribution": "summary-card", "context": ["platform": "web", "ui_version": 10, "size": "compact"]]
        ])
        let cardResult = try readResponse()["result"] as? [String: Any] ?? [:]
        let cardJSON = jsonValue(from: cardResult)
        XCTAssertEqual(displayedValues(cardJSON), ["2"])
        XCTAssertTrue(viewText(cardJSON).contains("支出"))
        XCTAssertTrue(viewText(cardJSON).contains(observedAt))

        try sendLine([
            "id": 5, "method": "ui.render",
            "params": ["contribution": "summary", "context": ["platform": "web", "ui_version": 10]]
        ])
        let pageJSON = jsonValue(from: try readResponse()["result"] as? [String: Any] ?? [:])
        XCTAssertEqual(displayedValues(pageJSON), ["2"])
        XCTAssertTrue(viewText(pageJSON).contains("只读摘要"))

        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: fixtureFile.path)
        try sendLine([
            "id": 6, "method": "ui.render",
            "params": ["contribution": "summary-card", "context": ["platform": "web", "ui_version": 10, "size": "compact"]]
        ])
        let deniedJSON = jsonValue(from: try readResponse()["result"] as? [String: Any] ?? [:])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fixtureFile.path)
        XCTAssertEqual(displayedValues(deniedJSON), [])
        XCTAssertTrue(viewText(deniedJSON).contains("未授权"))

        try sendLine([
            "id": 7, "method": "ui.render",
            "params": ["contribution": "unknown", "context": [:]]
        ])
        let unknownResp = try readResponse()
        let err = unknownResp["error"] as? [String: Any] ?? [:]
        XCTAssertEqual(err["code"] as? String, "no_contribution")

        inPipe.fileHandleForWriting.closeFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    // Free-exploration counterexample: different synthetic input, two allowed categories,
    // duplicate allow entry, zero-count category, and an invalid allow entry.
    func testCounterexample_differentSyntheticInputMultipleAllowAndInvalidAllow() {
        let notes = CategorySummary(spaceId: "s2", categoryKey: "notes", categoryName: "笔记", count: 0)
        let otherTime = "2026-01-02T08:00:00Z"
        var config = baseConfig
        config["allow"] = " s1:expense , s2:notes , s1:expense "
        let service = makeService([
            .snapshot(SummarySnapshot(categories: [expense, notes, secret], observedAt: otherTime)),
            .snapshot(SummarySnapshot(categories: [expense, notes, secret], observedAt: otherTime))
        ], config: config)
        let card = service.render(contribution: "summary-card")
        XCTAssertEqual(displayedValues(card), ["2", "0"])
        XCTAssertTrue(viewText(card).contains("支出"))
        XCTAssertTrue(viewText(card).contains("笔记"))
        XCTAssertTrue(viewText(card).contains(otherTime))
        XCTAssertFalse(viewText(card).contains("隐私备忘"))

        let page = service.render(contribution: "summary")
        XCTAssertEqual(displayedValues(page), ["2", "0"])
        XCTAssertFalse(viewText(page).contains("隐私备忘"))

        config["allow"] = "s1-without-colon"
        let invalidService = makeService([.snapshot(snapshot([expense]))], config: config)
        let invalidCard = invalidService.render(contribution: "summary-card")
        XCTAssertEqual(displayedValues(invalidCard), [], "invalid allow configuration must fail closed")
        XCTAssertTrue(viewText(invalidCard).contains("暂不可用"))
    }

    private func jsonValue(from any: Any) -> JSONValue {
        if let string = any as? String { return .string(string) }
        if let number = any as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return .bool(number.boolValue) }
            return .int(number.intValue)
        }
        if let array = any as? [Any] { return .array(array.map { jsonValue(from: $0) }) }
        if let dict = any as? [String: Any] {
            var out: [String: JSONValue] = [:]
            for (k, v) in dict { out[k] = jsonValue(from: v) }
            return .object(out)
        }
        return .null
    }
}

private final class LineReader {
    private let handle: FileHandle
    private var buffer = Data()

    init(pipe: Pipe) {
        self.handle = pipe.fileHandleForReading
    }

    func readLine() -> String? {
        while true {
            if let index = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer.subdata(in: buffer.startIndex..<index)
                buffer.removeSubrange(buffer.startIndex...index)
                return String(decoding: lineData, as: UTF8.self)
            }
            let chunk = handle.availableData
            if chunk.isEmpty {
                if buffer.isEmpty { return nil }
                let line = String(decoding: buffer, as: UTF8.self)
                buffer.removeAll()
                return line
            }
            buffer.append(chunk)
        }
    }
}

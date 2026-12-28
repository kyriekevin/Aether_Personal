import Foundation
import CryptoKit
import Darwin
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
        "allow": "s1:expense"
    ]

    private let expense = CategorySummary(spaceId: "s1", categoryKey: "expense", categoryName: "支出", count: 2)
    private let secret = CategorySummary(spaceId: "s1", categoryKey: "secret", categoryName: "隐私备忘", count: 1)
    private let observedAt = ObservationTime(rawValue: "2026-12-26T04:34:00Z")
    private let friendlyObservedAt = "2026-12-26 12:34（Asia/Shanghai）"

    private func snapshot(_ categories: [CategorySummary]) -> SummarySnapshot {
        SummarySnapshot(categories: categories, observedAt: observedAt)
    }

    private func repoRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func binaryPath(env: String, fallback: String, label: String) -> String? {
        let path = ProcessInfo.processInfo.environment[env] ?? fallback
        guard FileManager.default.isExecutableFile(atPath: path) else {
            XCTFail("\(label) not found at \(path)")
            return nil
        }
        return path
    }

    private func realUserHomeDirectory() -> String {
        if let pw = getpwuid(getuid()), let homeCStr = pw.pointee.pw_dir {
            let path = String(cString: homeCStr)
            if !path.isEmpty {
                return path
            }
        }
        return NSHomeDirectory()
    }

    private struct SemVer: Comparable {
        let major: Int
        let minor: Int
        let patch: Int

        static func < (lhs: SemVer, rhs: SemVer) -> Bool {
            (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
        }
    }

    private func expandTildeAgainstRealHome(_ rawPath: String) -> String {
        let home = realUserHomeDirectory()
        if rawPath == "~" { return home }
        if rawPath.hasPrefix("~/") {
            let trimmed = home.hasSuffix("/") ? String(home.dropLast()) : home
            return trimmed + String(rawPath.dropFirst(1))
        }
        return rawPath
    }

    private func isExecutableRegularFile(atPath path: String) -> Bool {
        var st = stat()
        guard stat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
            return false
        }
        return FileManager.default.isExecutableFile(atPath: path)
    }

    private func parseStrictSemVer(_ name: String) -> SemVer? {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var nums: [Int] = []
        for part in parts {
            guard !part.isEmpty else { return nil }
            if part.count > 1 && part.first == "0" { return nil }
            for scalar in part.unicodeScalars {
                guard scalar.value >= 0x30 && scalar.value <= 0x39 else { return nil }
            }
            guard let n = Int(part) else { return nil }
            nums.append(n)
        }
        return SemVer(major: nums[0], minor: nums[1], patch: nums[2])
    }

    private func resolveSpacesBinaryPath() -> String? {
        let env = ProcessInfo.processInfo.environment
        for key in ["PA_SPACES_BIN", "PERSONA_SPACES_BIN"] {
            if let raw = env[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
                let explicit = expandTildeAgainstRealHome(raw)
                if isExecutableRegularFile(atPath: explicit) {
                    return explicit
                }
                XCTFail("Spaces binary from \(key) is not an executable regular file at \(explicit)")
                return nil
            }
        }
        let installedRoot = URL(fileURLWithPath: realUserHomeDirectory())
            .appendingPathComponent(".persona/extensions/installed/spaces", isDirectory: true)
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: installedRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            XCTFail("Installed Spaces directory not found at \(installedRoot.path)")
            return nil
        }
        var best: (version: SemVer, path: String)?
        for entry in entries {
            var entryIsDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: entry.path, isDirectory: &entryIsDir),
                  entryIsDir.boolValue,
                  let ver = parseStrictSemVer(entry.lastPathComponent) else {
                continue
            }
            let candidate = entry.appendingPathComponent("bin/spaces-darwin-arm64").path
            guard isExecutableRegularFile(atPath: candidate) else {
                continue
            }
            if best == nil || ver > best!.version {
                best = (ver, candidate)
            }
        }
        guard let best else {
            XCTFail("No executable installed Spaces binary found under \(installedRoot.path)")
            return nil
        }
        return best.path
    }

    private func friendlyTimeMatch(in text: String) -> String? {
        guard let range = text.range(
            of: #"\d{4}-\d{2}-\d{2} \d{2}:\d{2}（Asia/Shanghai）"#,
            options: .regularExpression
        ) else { return nil }
        return String(text[range])
    }

    private func containsRawISOTime(_ text: String) -> Bool {
        text.range(of: #"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}"#, options: .regularExpression) != nil
    }

    private func hasStandaloneToken(_ token: String, in text: String) -> Bool {
        text.split { $0.isWhitespace || $0.isNewline }.contains { String($0) == token }
    }

    /// Synthetic fixture shared by the real-bridge, protocol-runtime and isolated-host checks.
    private func loadSyntheticFixture() throws -> [String: Any] {
        let url = repoRoot().appendingPathComponent("host/scripts/synthetic_spaces_fixture.json")
        let data = try Data(contentsOf: url)
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    private func makeTempWorkspace(prefix: String) throws -> (root: URL, dataDir: URL, toolsDir: URL, extData: URL, spacesBin: URL) {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        let dataDir = temp.appendingPathComponent("data", isDirectory: true)
        let toolsDir = temp.appendingPathComponent("tools", isDirectory: true)
        let extData = temp.appendingPathComponent("ext-data", isDirectory: true)
        for dir in [dataDir, toolsDir, extData] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let spacesBin = toolsDir.appendingPathComponent("spaces-darwin-arm64")
        return (temp, dataDir, toolsDir, extData, spacesBin)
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
        XCTAssertTrue(viewText(card).contains("2026-12-26 12:34（Asia/Shanghai）"), "card must show friendly observation time with timezone")
        XCTAssertFalse(viewText(card).contains(observedAt.rawValue), "card must not print raw ISO UTC time")
        XCTAssertFalse(viewText(card).contains("s1:expense"), "card must not print technical identifiers")

        let page = service.render(contribution: "summary")
        XCTAssertEqual(displayedValues(page), ["2"], "page must show the authorized count")
        XCTAssertTrue(viewText(page).contains("2026-12-26 12:34（Asia/Shanghai）"), "page must show friendly observation time with timezone")
        XCTAssertFalse(viewText(page).contains(observedAt.rawValue), "page must not print raw ISO UTC time")
        XCTAssertFalse(viewText(page).contains("s1:expense"), "page must not print technical identifiers")
        XCTAssertFalse(viewText(page).contains("expense"), "page must not print technical category keys")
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
        XCTAssertTrue(viewText(card).contains(friendlyObservedAt), "card must show the old observation time")
        XCTAssertFalse(viewText(card).contains(observedAt.rawValue), "card must not print raw ISO UTC time")
        XCTAssertTrue(viewText(card).contains("暂不可用"), "card must mark the data unavailable/stale")

        let page = service.render(contribution: "summary")
        XCTAssertEqual(displayedValues(page), ["2"], "page must show the cached old count when unavailable")
        XCTAssertTrue(viewText(page).contains(friendlyObservedAt), "page must show the old observation time")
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

        let card = service.render(contribution: "summary-card")
        XCTAssertEqual(displayedValues(card), [], "denied card must show no count")
        XCTAssertFalse(viewText(card).contains("支出"), "denied card must not show the category summary")
        XCTAssertFalse(viewText(card).contains(friendlyObservedAt), "denied card must not show the old summary time")
        XCTAssertFalse(viewText(card).contains(observedAt.rawValue), "denied card must not show raw time")
        XCTAssertTrue(viewText(card).contains("未授权"), "denied card must explain the permission state")

        let page = service.render(contribution: "summary")
        XCTAssertEqual(displayedValues(page), [], "denied page must show no count")
        XCTAssertFalse(viewText(page).contains("支出"), "denied page must not show the category summary")
        XCTAssertFalse(viewText(page).contains(friendlyObservedAt), "denied page must not show the old summary time")
        XCTAssertTrue(viewText(page).contains("未授权"), "denied page must explain the permission state")

        let unavailableAfterDenial = service.render(contribution: "summary-card")
        XCTAssertEqual(displayedValues(unavailableAfterDenial), [], "no stale value may return after a denial")
        XCTAssertTrue(viewText(unavailableAfterDenial).contains("暂不可用"))
    }

    // Standards H1 (AC2): a cached summary is bound to the authorization scope it was fetched under.
    func testAC2_narrowedAuthorizationDoesNotLeakCachedCategoryWhenUnavailable() {
        var broad = baseConfig
        broad["allow"] = "s1:expense,s1:secret"
        let service = makeService([
            .snapshot(snapshot([expense, secret])),
            .unavailable,
            .unavailable,
            .unavailable
        ], config: broad)
        let warm = service.render(contribution: "summary-card")
        XCTAssertEqual(displayedValues(warm), ["2", "1"], "warm cache shows both authorized categories")

        var narrowed = baseConfig
        narrowed["allow"] = "s1:expense"
        service.updateConfiguration(narrowed)
        let card = service.render(contribution: "summary-card")
        XCTAssertEqual(displayedValues(card), ["2"], "narrowed authorization shows only the still-allowed count")
        XCTAssertFalse(viewText(card).contains("隐私备忘"), "removed category name must not come from stale cache")
        XCTAssertFalse(viewText(card).contains("secret"), "removed category key must not come from stale cache")
        XCTAssertTrue(viewText(card).contains("暂不可用"), "card still marks the data stale")

        let page = service.render(contribution: "summary")
        XCTAssertEqual(displayedValues(page), ["2"], "narrowed page shows only the still-allowed count")
        XCTAssertFalse(viewText(page).contains("隐私备忘"))
        XCTAssertFalse(viewText(page).contains("secret"))

        var unrelated = baseConfig
        unrelated["allow"] = "s2:notes"
        service.updateConfiguration(unrelated)
        let dropped = service.render(contribution: "summary-card")
        XCTAssertEqual(displayedValues(dropped), [], "stale cache for no longer allowed categories is dropped")
        XCTAssertFalse(viewText(dropped).contains("支出"))
        XCTAssertFalse(viewText(dropped).contains("隐私备忘"))
        XCTAssertFalse(viewText(dropped).contains("2"))
        XCTAssertTrue(viewText(dropped).contains("暂不可用"))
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
        let root = repoRoot()
        guard let bridgePath = binaryPath(
            env: "PA_BRIDGE_BIN",
            fallback: root.appendingPathComponent("bridge/.build/release/pa-bridge").path,
            label: "pa-bridge binary"
        ), let spacesSource = resolveSpacesBinaryPath() else { return }

        let ws = try makeTempWorkspace(prefix: "pa23-bridge")
        let wsRoot = ws.root
        addTeardownBlock { try? FileManager.default.removeItem(at: wsRoot) }
        try FileManager.default.copyItem(atPath: spacesSource, toPath: ws.spacesBin.path)

        let fixtureFile = ws.dataDir.appendingPathComponent("spaces.json")
        let fixture = try loadSyntheticFixture()
        try JSONSerialization.data(withJSONObject: fixture, options: [.sortedKeys]).write(to: fixtureFile)
        let hashBefore = SHA256.hash(data: try Data(contentsOf: fixtureFile))
            .map { String(format: "%02x", $0) }.joined()

        let config: [String: String] = [
            "bridge_path": bridgePath,
            "spaces_bin": ws.spacesBin.path,
            "data_dir": ws.dataDir.path,
            "allow": "s1:expense"
        ]
        let service = SummaryService(
            rawConfig: config,
            extensionDataDir: ws.extData.path,
            source: BridgeSummarySource()
        )

        let card = service.render(contribution: "summary-card")
        let cardText = viewText(card)
        XCTAssertEqual(displayedValues(card), ["2"], "real bridge must return the synthetic count 2")
        XCTAssertTrue(cardText.contains("支出"))
        let freshFriendlyTime = friendlyTimeMatch(in: cardText)
        XCTAssertNotNil(freshFriendlyTime, "card must show friendly observation time")
        XCTAssertFalse(containsRawISOTime(cardText), "card must not print raw ISO UTC time")
        XCTAssertFalse(cardText.contains("隐私备忘"))
        XCTAssertFalse(cardText.contains("DO_NOT_LEAK"))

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

        // Disconnected after a cached summary (Spaces binary unavailable).
        let service2 = SummaryService(
            rawConfig: config,
            extensionDataDir: ws.extData.path,
            source: BridgeSummarySource()
        )
        let freshAgain = service2.render(contribution: "summary-card")
        XCTAssertEqual(displayedValues(freshAgain), ["2"])
        let freshTime = friendlyTimeMatch(in: viewText(freshAgain))
        XCTAssertNotNil(freshTime)
        let hiddenBin = ws.toolsDir.appendingPathComponent("spaces-hidden")
        try FileManager.default.moveItem(at: ws.spacesBin, to: hiddenBin)
        let staleCard = service2.render(contribution: "summary-card")
        try FileManager.default.moveItem(at: hiddenBin, to: ws.spacesBin)
        XCTAssertEqual(displayedValues(staleCard), ["2"], "disconnect keeps the old value")
        XCTAssertTrue(viewText(staleCard).contains(freshTime ?? ""), "disconnect shows the old observation time")
        XCTAssertTrue(viewText(staleCard).contains("暂不可用"))

        let hashFinal = SHA256.hash(data: try Data(contentsOf: fixtureFile))
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hashBefore, hashFinal, "synthetic fixture must be unchanged after all cases")
    }

    // Slice 6: extension protocol 1 runtime seam (real extension executable, no host).
    func testProtocolRuntime_initializeManifestRenderAndPermissionRevocation() throws {
        let root = repoRoot()
        guard let extensionBin = binaryPath(
            env: "PA_HOST_EXTENSION_BIN",
            fallback: root.appendingPathComponent("host/.build/debug/personal-summary-extension").path,
            label: "extension executable; run swift build"
        ), let bridgePath = binaryPath(
            env: "PA_BRIDGE_BIN",
            fallback: root.appendingPathComponent("bridge/.build/release/pa-bridge").path,
            label: "pa-bridge binary"
        ), let spacesSource = resolveSpacesBinaryPath() else { return }

        let ws = try makeTempWorkspace(prefix: "pa23-proto")
        let wsRoot = ws.root
        addTeardownBlock { try? FileManager.default.removeItem(at: wsRoot) }
        try FileManager.default.copyItem(atPath: spacesSource, toPath: ws.spacesBin.path)

        let fixtureFile = ws.dataDir.appendingPathComponent("spaces.json")
        let fixture = try loadSyntheticFixture()
        try JSONSerialization.data(withJSONObject: fixture, options: [.sortedKeys]).write(to: fixtureFile)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: extensionBin)
        process.environment = [
            "PATH": "/usr/bin:/bin",
            "HOME": ws.root.path,
            "TMPDIR": ws.root.path,
            "PERSONA_EXTENSION_DIR": root.appendingPathComponent("host/extension").path,
            "PERSONA_EXTENSION_DATA": ws.extData.path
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
            "spaces_bin": ws.spacesBin.path,
            "data_dir": ws.dataDir.path,
            "allow": "s1:expense"
        ]
        try sendLine([
            "id": 1, "method": "initialize",
            "params": [
                "protocol": 1,
                "config": config,
                "extension": ["id": "personal-summary", "data_dir": ws.extData.path]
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
        XCTAssertTrue(ui.contains { ($0["id"] as? String) == "summary" && ($0["placement"] as? String) == "extension_page" },
                      "summary page must be an extension_page, not a host navigation entry")
        XCTAssertFalse(ui.contains { ($0["placement"] as? String) == "nav_page" }, "manifest must not add host navigation entries")
        let configuration = manifest["configuration"] as? [String: Any] ?? [:]
        let properties = configuration["properties"] as? [String: Any] ?? [:]
        XCTAssertNil(properties["clock"], "test clock hook must not be shipped in the manifest schema")

        try sendLine([
            "id": 4, "method": "ui.render",
            "params": ["contribution": "summary-card", "context": ["platform": "web", "ui_version": 10, "size": "compact"]]
        ])
        let cardResult = try readResponse()["result"] as? [String: Any] ?? [:]
        let cardJSON = jsonValue(from: cardResult)
        XCTAssertEqual(displayedValues(cardJSON), ["2"])
        XCTAssertTrue(viewText(cardJSON).contains("支出"))
        XCTAssertNotNil(friendlyTimeMatch(in: viewText(cardJSON)), "card must show friendly observation time")
        XCTAssertFalse(containsRawISOTime(viewText(cardJSON)), "card must not print raw ISO UTC time")
        XCTAssertFalse(viewText(cardJSON).contains("隐私备忘"))
        XCTAssertFalse(viewText(cardJSON).contains("DO_NOT_LEAK"))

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
            "id": 7, "method": "ui.action",
            "params": ["contribution": "summary", "action": "refresh", "context": ["platform": "web", "ui_version": 10]]
        ])
        let refreshResp = try readResponse()
        let refreshResult = refreshResp["result"] as? [String: Any] ?? [:]
        let refreshedJSON = jsonValue(from: refreshResult["view"] as? [String: Any] ?? [:])
        XCTAssertEqual(displayedValues(refreshedJSON), ["2"], "refresh action must re-read and return a fresh view")
        XCTAssertTrue(viewText(refreshedJSON).contains("只读摘要"))

        try sendLine([
            "id": 8, "method": "ui.render",
            "params": ["contribution": "unknown", "context": [:]]
        ])
        let unknownResp = try readResponse()
        let err = unknownResp["error"] as? [String: Any] ?? [:]
        XCTAssertEqual(err["code"] as? String, "no_contribution")

        inPipe.fileHandleForWriting.closeFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    // Standards m5: card shows every authorized category count instead of silently truncating.
    func testCardShowsAllAuthorizedCountsWithExplicitOverflow() {
        let categories = (1...7).map { index in
            CategorySummary(spaceId: "s1", categoryKey: "c\(index)", categoryName: "分类\(index)", count: index)
        }
        let allow = categories.map { "s1:c\($0.count)" }.joined(separator: ",")
        var config = baseConfig
        config["allow"] = allow
        let service = makeService([.snapshot(snapshot(categories))], config: config)
        let card = service.render(contribution: "summary-card")
        let text = viewText(card)
        for index in 1...7 {
            XCTAssertTrue(text.contains("分类\(index)"), "card must show category \(index) without silent truncation")
            XCTAssertTrue(hasStandaloneToken(String(index), in: text), "card must show count \(index) without hiding it")
        }
        XCTAssertTrue(text.contains("另有 1 个已授权分类：分类7 7"), "overflow must be explicit and still list hidden counts")
    }

    // Free-exploration counterexample: different synthetic input, two allowed categories,
    // duplicate allow entry, zero-count category, and an invalid allow entry.
    func testCounterexample_differentSyntheticInputMultipleAllowAndInvalidAllow() {
        let notes = CategorySummary(spaceId: "s2", categoryKey: "notes", categoryName: "笔记", count: 0)
        let otherTime = ObservationTime(rawValue: "2026-01-02T08:00:00Z")
        let friendlyOtherTime = "2026-01-02 16:00（Asia/Shanghai）"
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
        XCTAssertTrue(viewText(card).contains(friendlyOtherTime))
        XCTAssertFalse(viewText(card).contains(otherTime.rawValue))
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

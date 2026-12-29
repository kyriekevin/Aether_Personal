import CryptoKit
import Darwin
import Foundation
import XCTest
@testable import PersonalSpacesBridge

final class PairedExchangeBridgeTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pa24-bridge-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    private func writeSyntheticMultiCategoryDataset(to url: URL) throws {
        let obj: [String: Any] = [
            "source_instance": "paired-mac/pa24/mac-cli-01",
            "space_id": "life-synth",
            "space_name": "合成生活空间",
            "observed_at": "2026-12-26T04:34:00Z",
            "categories": [
                [
                    "category_key": "device",
                    "category_name": "数码设备",
                    "kind": "business",
                    "fields": ["model", "note", "purchased_on", "serial", "secret_internal"]
                ],
                [
                    "category_key": "health",
                    "category_name": "健康睡眠",
                    "kind": "business",
                    "fields": ["sleep_hours", "heart_rate"]
                ],
                [
                    "category_key": "finance",
                    "category_name": "财务账单",
                    "kind": "business",
                    "fields": ["amount_cents", "card_last4"]
                ]
            ],
            "entries": [
                [
                    "id": "dev-01",
                    "category_key": "device",
                    "title": "MacBook Pro 14（合成）",
                    "status": "在用",
                    "phase": "doing",
                    "values": [
                        "model": "M4 Pro",
                        "serial": "SN-CLI-001",
                        "purchased_on": "2025-05-01",
                        "note": "开发主机",
                        "secret_internal": "MUST-NOT-LEAK"
                    ],
                    "created": "2026-12-26T04:34:00Z",
                    "updated": "2026-12-26T04:34:00Z"
                ],
                [
                    "id": "health-01",
                    "category_key": "health",
                    "title": "睡眠 7 小时",
                    "status": "已记",
                    "phase": "done",
                    "values": ["sleep_hours": 7, "heart_rate": 60]
                ],
                [
                    "id": "finance-01",
                    "category_key": "finance",
                    "title": "信用卡账单",
                    "status": "已入账",
                    "phase": "done",
                    "values": ["amount_cents": 28600, "card_last4": "4321"]
                ]
            ]
        ]
        let data = try JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
        try data.write(to: url, options: .atomic)
    }

    func testAC1_BridgeSingleCategoryFilterStripsHealthFinanceAndDisallowedFieldsBeforeEncryption() throws {
        let datasetURL = tempDir.appendingPathComponent("multi.json")
        try writeSyntheticMultiCategoryDataset(to: datasetURL)
        let dataset = try BridgeExchangeDataset.parse(data: Data(contentsOf: datasetURL))

        let prepared = try PairedExchangeBridgeService.prepareSingleCategoryPackageData(
            from: dataset,
            selectedCategoryKey: "device",
            allowedFields: ["model", "note", "purchased_on", "serial"]
        )
        let raw = String(decoding: prepared.data, as: UTF8.self)
        XCTAssertEqual(prepared.entryCount, 1)
        XCTAssertEqual(prepared.effectiveFields, ["model", "note", "purchased_on", "serial"])
        XCTAssertTrue(raw.contains("MacBook Pro 14（合成）"))
        XCTAssertFalse(raw.contains("health"))
        XCTAssertFalse(raw.contains("sleep_hours"))
        XCTAssertFalse(raw.contains("finance"))
        XCTAssertFalse(raw.contains("card_last4"))
        XCTAssertFalse(raw.contains("MUST-NOT-LEAK"))
    }

    func testAC1_BridgeCLIExchangePrepareAndPublicHostRejectionAndRealPersonaRejection() throws {
        let datasetURL = tempDir.appendingPathComponent("multi-cli.json")
        let envelopeURL = tempDir.appendingPathComponent("out-envelope.json")
        try writeSyntheticMultiCategoryDataset(to: datasetURL)
        let secret = String(repeating: "ab", count: 32)

        let rc = BridgeCLI.run(arguments: [
            "exchange-prepare",
            "--dataset", datasetURL.path,
            "--category", "  device  ",
            "--allow-fields", "model,serial,note,purchased_on",
            "--peer-device-id", "mac-cli-01",
            "--peer-name", "合成 MacBook Pro",
            "--recipient-device-id", "iphone-personal-local",
            "--pairing-secret", secret,
            "--version", "1",
            "--batch-id", "cli-batch-001",
            "--out", envelopeURL.path,
            "--format", "json"
        ])
        XCTAssertEqual(rc, 0)
        let envData = try Data(contentsOf: envelopeURL)
        let envText = String(decoding: envData, as: UTF8.self)
        XCTAssertFalse(envText.contains("MacBook Pro 14（合成）"), "Envelope ciphertext must not leak plaintext")
        XCTAssertFalse(envText.contains("sleep_hours"))
        XCTAssertFalse(envText.contains("card_last4"))
        XCTAssertFalse(envText.contains("plaintext_sha256"), "Cleartext header must not include unsalted plaintext_sha256")
        let decodedEnv = try JSONDecoder().decode(BridgeExchangeEnvelope.self, from: envData)
        XCTAssertEqual(decodedEnv.header.categoryKey, "device", "header.categoryKey must be trimmed")

        // Strict IPv4 loopback only (no silent ::1 -> IPv4 mismatch)
        XCTAssertTrue(PairedExchangeBridgeService.isStrictLoopbackHost("127.0.0.1"))
        XCTAssertTrue(PairedExchangeBridgeService.isStrictLoopbackHost("localhost"))
        XCTAssertFalse(PairedExchangeBridgeService.isStrictLoopbackHost("::1"))

        // Public host MUST be refused (exit code accessDenied = 12)
        let publicRC = BridgeCLI.run(arguments: [
            "exchange-send",
            "--host", "example.com",
            "--port", "443",
            "--envelope", envelopeURL.path,
            "--format", "json"
        ])
        XCTAssertEqual(publicRC, BridgeErrorCode.accessDenied.exitCode)

        // Real ~/.persona path MUST be refused
        let personaRC = BridgeCLI.run(arguments: [
            "exchange-prepare",
            "--dataset", "~/.persona/spaces.db",
            "--category", "device",
            "--allow-fields", "model",
            "--peer-device-id", "mac-cli-01",
            "--recipient-device-id", "iphone-personal-local",
            "--pairing-secret", secret,
            "--format", "json"
        ])
        XCTAssertEqual(personaRC, BridgeErrorCode.accessDenied.exitCode)
    }
}

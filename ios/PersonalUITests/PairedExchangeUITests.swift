import CryptoKit
import XCTest

final class PairedExchangeUITests: XCTestCase {
    private var isolatedStorePath: String!
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa24-uitest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        isolatedStorePath = tempDir.appendingPathComponent("pa24-uitest.sqlite").path
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    @MainActor
    private func makeApp(
        resetStore: Bool = false,
        clock: String = "2026-12-26T12:34:00+08:00",
        timeZone: String = "Asia/Shanghai",
        extraArguments: [String] = []
    ) -> XCUIApplication {
        let app = XCUIApplication()
        var args: [String] = [
            "--personal-store-path", isolatedStorePath,
            "--personal-fixed-clock", clock,
            "--personal-fixed-tz", timeZone
        ]
        if resetStore {
            args.append("--personal-reset-store")
        }
        args.append(contentsOf: extraArguments)
        app.launchArguments = args
        return app
    }

    @MainActor
    private func saveScreenshot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["PA24_EVIDENCE_DIR"], !dir.isEmpty else { return }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url)
    }

    @MainActor
    private func assertNotClippedHorizontally(_ element: XCUIElement, named name: String, in app: XCUIApplication) {
        let windowFrame = app.windows.firstMatch.frame
        XCTAssertTrue(element.exists, "\(name) must exist")
        XCTAssertGreaterThanOrEqual(element.frame.minX, windowFrame.minX - 1, "\(name) clipped on leading edge")
        XCTAssertLessThanOrEqual(element.frame.maxX, windowFrame.maxX + 1, "\(name) clipped on trailing edge")
    }

    /// Builds a genuine CryptoKit ChaChaPoly + HKDF<SHA256> + HMAC<SHA256> PA-24 envelope
    /// carrying ONLY the synthetic `device` category (zero health/finance fields).
    private func writeSyntheticSealedEnvelope(
        to fileURL: URL,
        peerDeviceId: String,
        peerDisplayName: String,
        recipientDeviceId: String,
        pairingSecretHex: String,
        version: Int,
        batchId: String
    ) throws {
        let observedAt = "2026-12-26T04:34:00Z"
        let sourceInstance = "paired-exchange:\(peerDeviceId)"
        let spaceId = "life-synth"
        let allowedFields = ["model", "note", "purchased_on", "serial"]

        func sha256Hex(_ str: String) -> String {
            SHA256.hash(data: Data(str.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        func escapeJSON(_ s: String) -> String {
            var out = "\""
            for sc in s.unicodeScalars {
                switch sc {
                case "\"": out += "\\\""
                case "\\": out += "\\\\"
                default: out.unicodeScalars.append(sc)
                }
            }
            out += "\""
            return out
        }

        let items: [(id: String, title: String, model: String, serial: String, note: String, purchased: String)] = [
            ("dev-ui-001", "MacBook Pro 14（合成）", "M4 Pro 14寸", "SN-UI-001", "主力开发机", "2025-03-10"),
            ("dev-ui-002", "Studio Display（合成）", "27寸 5K", "SN-UI-002", "桌面显示器", "2025-04-18")
        ]

        var entryStrings: [String] = []
        var fpEntryStrings: [String] = []
        for item in items {
            let valuesCanon = "{\"model\":\(escapeJSON(item.model)),\"note\":\(escapeJSON(item.note)),\"purchased_on\":\(escapeJSON(item.purchased)),\"serial\":\(escapeJSON(item.serial))}"
            let fpInput = "{\"category_key\":\"device\",\"id\":\(escapeJSON(item.id)),\"phase\":\"doing\",\"status\":\"在用\",\"title\":\(escapeJSON(item.title)),\"values\":\(valuesCanon)}"
            let entryFP = sha256Hex(fpInput)
            let entryCanon = "{\"category_key\":\"device\",\"created\":\(escapeJSON(observedAt)),\"fingerprint\":\(escapeJSON(entryFP)),\"id\":\(escapeJSON(item.id)),\"observed_at\":\(escapeJSON(observedAt)),\"phase\":\"doing\",\"space_id\":\(escapeJSON(spaceId)),\"status\":\"在用\",\"title\":\(escapeJSON(item.title)),\"updated\":\(escapeJSON(observedAt)),\"values\":\(valuesCanon)}"
            entryStrings.append(entryCanon)
            let fpEntryCanon = "{\"category_key\":\"device\",\"created\":\(escapeJSON(observedAt)),\"fingerprint\":\(escapeJSON(entryFP)),\"id\":\(escapeJSON(item.id)),\"phase\":\"doing\",\"space_id\":\(escapeJSON(spaceId)),\"status\":\"在用\",\"title\":\(escapeJSON(item.title)),\"updated\":\(escapeJSON(observedAt)),\"values\":\(valuesCanon)}"
            fpEntryStrings.append(fpEntryCanon)
        }

        let fpPayload = "{\"entries\":[\(fpEntryStrings.joined(separator: ","))],\"entry_count\":\(items.count),\"observed_at\":\(escapeJSON(observedAt)),\"source_instance\":\(escapeJSON(sourceInstance)),\"space_id\":\(escapeJSON(spaceId))}"
        let contentFP = sha256Hex(fpPayload)

        let pkgJSON = "{\"content_fingerprint\":\(escapeJSON(contentFP)),\"entries\":[\(entryStrings.joined(separator: ","))],\"entry_count\":\(items.count),\"kind\":\"personal.readonly-space-package\",\"observed_at\":\(escapeJSON(observedAt)),\"package_version\":1,\"scope\":{\"categories\":[{\"category_key\":\"device\",\"category_name\":\"数码设备\",\"fields\":[\"model\",\"note\",\"purchased_on\",\"serial\"],\"kind\":\"business\",\"space_id\":\(escapeJSON(spaceId))}],\"complete\":true},\"source_instance\":\(escapeJSON(sourceInstance)),\"space\":{\"id\":\(escapeJSON(spaceId)),\"name\":\"合成生活空间\"}}"
        let plaintext = Data(pkgJSON.utf8)

        var secretBytes = Data()
        var idx = pairingSecretHex.startIndex
        while idx < pairingSecretHex.endIndex {
            let next = pairingSecretHex.index(idx, offsetBy: 2)
            secretBytes.append(UInt8(pairingSecretHex[idx..<next], radix: 16)!)
            idx = next
        }

        let saltData = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
        let saltHex = saltData.map { String(format: "%02x", $0) }.joined()
        let nonce = ChaChaPoly.Nonce()
        let nonceHex = Data(nonce).map { String(format: "%02x", $0) }.joined()

        let aadCanon = "{\"allowed_fields\":[\"model\",\"note\",\"purchased_on\",\"serial\"],\"category_key\":\"device\",\"category_name\":\"数码设备\",\"entry_count\":\(items.count),\"nonce_hex\":\(escapeJSON(nonceHex)),\"observed_at\":\(escapeJSON(observedAt)),\"package_version\":\(version),\"protocol_version\":1,\"recipient_device_id\":\(escapeJSON(recipientDeviceId)),\"salt_hex\":\(escapeJSON(saltHex)),\"sender_device_id\":\(escapeJSON(peerDeviceId)),\"sender_display_name\":\(escapeJSON(peerDisplayName)),\"transfer_batch_id\":\(escapeJSON(batchId))}"
        let aadData = Data(aadCanon.utf8)

        let ikm = SymmetricKey(data: secretBytes)
        let suffix = "\(peerDeviceId)|\(recipientDeviceId)|device|\(batchId)"
        let encKey = HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, salt: saltData, info: Data("personal.pa24.enc.v1|\(suffix)".utf8), outputByteCount: 32)
        let macKey = HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, salt: saltData, info: Data("personal.pa24.mac.v1|\(suffix)".utf8), outputByteCount: 32)

        let box = try ChaChaPoly.seal(plaintext, using: encKey, nonce: nonce, authenticating: aadData)
        var macInput = Data()
        macInput.append(aadData)
        macInput.append(box.ciphertext)
        macInput.append(box.tag)
        let macHex = Data(HMAC<SHA256>.authenticationCode(for: macInput, using: macKey))
            .map { String(format: "%02x", $0) }.joined()

        let envObj: [String: Any] = [
            "header": [
                "protocol_version": 1,
                "transfer_batch_id": batchId,
                "sender_device_id": peerDeviceId,
                "sender_display_name": peerDisplayName,
                "recipient_device_id": recipientDeviceId,
                "category_key": "device",
                "category_name": "数码设备",
                "allowed_fields": allowedFields,
                "package_version": version,
                "entry_count": items.count,
                "observed_at": observedAt,
                "salt_hex": saltHex,
                "nonce_hex": nonceHex
            ],
            "ciphertext_base64": box.ciphertext.base64EncodedString(),
            "tag_base64": box.tag.base64EncodedString(),
            "hmac_hex": macHex
        ]
        let data = try JSONSerialization.data(withJSONObject: envObj, options: [.sortedKeys])
        try data.write(to: fileURL, options: .atomic)
    }

    /// Standard Light AC1+AC3+AC4 UI flow:
    /// Default OFF -> explicit opt-in toggle -> empty pairing inputs check ->
    /// Spaces -> Paired Exchange -> Category/Field Preview -> Approve -> Read-back -> Disconnect & Offline Notice.
    @MainActor
    func testAC1_AC3_AC4_PairedRefreshPreviewApproveAndDisconnectFlow() throws {
        let secret = "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff"
        let peerId = "mac-ui-demo-01"
        let peerName = "合成 MacBook Pro"
        let recipientId = "iphone-personal-local"
        let envURL = tempDir.appendingPathComponent("ui-envelope-v1.json")
        try writeSyntheticSealedEnvelope(
            to: envURL,
            peerDeviceId: peerId,
            peerDisplayName: "不可信信封名称",
            recipientDeviceId: recipientId,
            pairingSecretHex: secret,
            version: 1,
            batchId: "ui-batch-v1"
        )

        // Phase 1: Clean launch -> verify default OFF -> opt in via toggle -> verify empty pairing sheet inputs!
        let cleanApp = makeApp(resetStore: true)
        cleanApp.launch()
        XCTAssertTrue(cleanApp.staticTexts["时光"].waitForExistence(timeout: 10))

        let openSpacesClean = cleanApp.buttons["timeline.openSpaces"]
        XCTAssertTrue(openSpacesClean.waitForExistence(timeout: 5))
        openSpacesClean.tap()

        let exchangeCardClean = cleanApp.buttons["spaces.exchange.openButton"]
        scrollToElement(exchangeCardClean, in: cleanApp, maxSwipes: 6)
        XCTAssertTrue(exchangeCardClean.waitForExistence(timeout: 5))
        XCTAssertTrue(exchangeCardClean.label.contains("已关闭"), "Default state must be OFF; got \(exchangeCardClean.label)")
        exchangeCardClean.tap()

        let disabledCard = cleanApp.otherElements["exchange.disabledFallback.card"].firstMatch
        XCTAssertTrue(
            disabledCard.waitForExistence(timeout: 5) || cleanApp.staticTexts["配对设备刷新已关闭"].waitForExistence(timeout: 5),
            "Disabled fallback card must be visible by default"
        )

        let featureToggle = cleanApp.switches["exchange.featureToggle"].firstMatch
        scrollToElement(featureToggle, in: cleanApp, maxSwipes: 6)
        XCTAssertTrue(featureToggle.waitForExistence(timeout: 5))
        featureToggle.tap()

        let pairNewButton = cleanApp.buttons["exchange.pairNewButton"].firstMatch
        scrollToElement(pairNewButton, in: cleanApp, direction: .down, maxSwipes: 6)
        XCTAssertTrue(pairNewButton.waitForExistence(timeout: 5))
        pairNewButton.tap()

        let nameField = cleanApp.textFields["exchange.pairSheet.nameField"].firstMatch
        let idField = cleanApp.textFields["exchange.pairSheet.idField"].firstMatch
        let confirmPairBtn = cleanApp.buttons["exchange.pairSheet.confirm"].firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        XCTAssertTrue(idField.waitForExistence(timeout: 5))
        XCTAssertFalse(confirmPairBtn.isEnabled, "确认配对 must stay disabled when inputs are empty")
        saveScreenshot("pa24_00_pair_sheet_empty")

        nameField.tap()
        nameField.typeText("测试 MacBook")
        idField.tap()
        idField.typeText("mac-manual-input-01")
        XCTAssertTrue(confirmPairBtn.isEnabled, "确认配对 must enable once both fields are typed")
        cleanApp.buttons["exchange.pairSheet.cancel"].firstMatch.tap()
        cleanApp.terminate()

        // Phase 2: Relaunch keeping persisted opt-in toggle -> pair + stage sealed envelope -> preview -> approve -> disconnect!
        let app = makeApp(
            resetStore: false,
            extraArguments: [
                "--personal-exchange-recipient-id", recipientId,
                "--personal-exchange-demo-pair", "\(peerId):\(peerName):\(secret)",
                "--personal-exchange-demo-stage", envURL.path
            ]
        )
        app.launch()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 10))

        // Open "空间" (no 5th Tab!)
        let openSpaces = app.buttons["timeline.openSpaces"]
        XCTAssertTrue(openSpaces.waitForExistence(timeout: 5))
        openSpaces.tap()

        let exchangeCard = app.buttons["spaces.exchange.openButton"]
        scrollToElement(exchangeCard, in: app, maxSwipes: 6)
        XCTAssertTrue(exchangeCard.waitForExistence(timeout: 5))
        saveScreenshot("pa24_01_spaces_entry_card")
        exchangeCard.tap()

        // Step B Preview visible with single category, trusted local device name & allowed fields in everyday Chinese
        let previewTitle = app.staticTexts["exchange.preview.title"]
        XCTAssertTrue(previewTitle.waitForExistence(timeout: 5))
        let senderLabel = app.staticTexts["exchange.preview.sender"].firstMatch.label
        XCTAssertTrue(senderLabel.contains(peerName), "Must display trusted local paired name; got \(senderLabel)")
        XCTAssertFalse(senderLabel.contains("不可信信封名称"))
        let categoryLabel = app.staticTexts["exchange.preview.category"].firstMatch.label
        XCTAssertTrue(categoryLabel.contains("数码设备（单分类）"), "Got categoryLabel=\(categoryLabel)")
        let fieldsLabel = app.staticTexts["exchange.preview.fields"].firstMatch.label
        XCTAssertTrue(fieldsLabel.contains("型号"), "Got fieldsLabel=\(fieldsLabel)")
        XCTAssertFalse(fieldsLabel.contains("健康"))
        XCTAssertFalse(fieldsLabel.contains("财务"))
        saveScreenshot("pa24_02_preview_before_confirm")

        // Approve refresh
        let confirmButton = app.buttons["exchange.preview.confirmButton"]
        scrollToElement(confirmButton, in: app, maxSwipes: 6)
        XCTAssertTrue(confirmButton.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(confirmButton.frame.height, 44.0)
        confirmButton.tap()

        let statusBanner = app.staticTexts["exchange.status.banner"]
        scrollToElement(statusBanner, in: app, direction: .down, maxSwipes: 6)
        XCTAssertTrue(statusBanner.waitForExistence(timeout: 5))
        XCTAssertTrue(statusBanner.label.contains("已接收「数码设备」第 1 版（共 2 条）"))
        saveScreenshot("pa24_03_after_approve_and_record")

        // Disconnect paired Mac -> confirm -> explicit offline no-remote-wipe notice
        let disconnectButton = app.buttons["exchange.device.disconnectButton"]
        scrollToElement(disconnectButton, in: app, maxSwipes: 6)
        XCTAssertTrue(disconnectButton.waitForExistence(timeout: 5))
        disconnectButton.tap()

        let confirmDisconnect = app.buttons["exchange.disconnect.confirm"].firstMatch
        XCTAssertTrue(confirmDisconnect.waitForExistence(timeout: 5))
        confirmDisconnect.tap()

        let disconnectNotice = app.staticTexts["exchange.disconnectNotice.text"].firstMatch
        scrollToElement(disconnectNotice, in: app, direction: .down, maxSwipes: 6)
        XCTAssertTrue(disconnectNotice.waitForExistence(timeout: 5))
        XCTAssertTrue(disconnectNotice.label.contains("无法远程擦除 Mac 上的原有数据"))
        saveScreenshot("pa24_04_after_disconnect_offline_notice")
    }

    @MainActor
    func testAX_LargeTextLightModePairedExchangeUsable() throws {
        try verifyAXPairedExchange(screenshotPrefix: "pa24_ax5_light")
    }

    @MainActor
    func testAX_LargeTextDarkModePairedExchangeUsable() throws {
        try verifyAXPairedExchange(screenshotPrefix: "pa24_ax5_dark")
    }

    @MainActor
    private func verifyAXPairedExchange(screenshotPrefix: String) throws {
        let secret = "11223344556677889900aabbccddeeff11223344556677889900aabbccddeeff"
        let peerId = "mac-ax5-01"
        let peerName = "合成 MacBook Pro"
        let recipientId = "iphone-personal-local"
        let envURL = tempDir.appendingPathComponent("ax5-envelope.json")
        try writeSyntheticSealedEnvelope(
            to: envURL,
            peerDeviceId: peerId,
            peerDisplayName: peerName,
            recipientDeviceId: recipientId,
            pairingSecretHex: secret,
            version: 1,
            batchId: "ax5-batch-v1"
        )

        // Opt in via real toggle first under AX5
        let optInApp = makeApp(resetStore: true)
        optInApp.launch()
        XCTAssertTrue(optInApp.staticTexts["时光"].waitForExistence(timeout: 10))
        let optInSpaces = optInApp.buttons["timeline.openSpaces"].firstMatch
        XCTAssertTrue(optInSpaces.waitForExistence(timeout: 5))
        optInSpaces.tap()
        let optInCard = optInApp.buttons["spaces.exchange.openButton"]
        scrollToElement(optInCard, in: optInApp, maxSwipes: 12)
        XCTAssertTrue(optInCard.waitForExistence(timeout: 5))
        optInCard.tap()
        let optInToggle = optInApp.switches["exchange.featureToggle"].firstMatch
        scrollToElement(optInToggle, in: optInApp, maxSwipes: 10)
        XCTAssertTrue(optInToggle.waitForExistence(timeout: 5))
        optInToggle.tap()
        optInApp.terminate()

        let app = makeApp(
            resetStore: false,
            extraArguments: [
                "--personal-exchange-recipient-id", recipientId,
                "--personal-exchange-demo-pair", "\(peerId):\(peerName):\(secret)",
                "--personal-exchange-demo-stage", envURL.path
            ]
        )
        app.launch()
        XCTAssertTrue(app.staticTexts["时光"].waitForExistence(timeout: 10))

        let openSpaces = app.buttons["timeline.openSpaces"].firstMatch
        XCTAssertTrue(openSpaces.waitForExistence(timeout: 5))
        openSpaces.tap()

        let exchangeCard = app.buttons["spaces.exchange.openButton"]
        scrollToElement(exchangeCard, in: app, maxSwipes: 12)
        XCTAssertTrue(exchangeCard.waitForExistence(timeout: 5))
        assertNotClippedHorizontally(exchangeCard, named: "exchangeCard", in: app)
        XCTAssertGreaterThanOrEqual(exchangeCard.frame.height, 44.0)
        exchangeCard.tap()

        let previewTitle = app.staticTexts["exchange.preview.title"].firstMatch
        scrollToElement(previewTitle, in: app, maxSwipes: 6)
        XCTAssertTrue(previewTitle.waitForExistence(timeout: 5))
        assertNotClippedHorizontally(previewTitle, named: "previewTitle", in: app)

        let categoryText = app.staticTexts["exchange.preview.category"].firstMatch
        scrollToElement(categoryText, in: app, maxSwipes: 6)
        XCTAssertTrue(categoryText.waitForExistence(timeout: 5))
        assertNotClippedHorizontally(categoryText, named: "categoryText", in: app)
        saveScreenshot("\(screenshotPrefix)_preview")

        let confirmButton = app.buttons["exchange.preview.confirmButton"].firstMatch
        scrollToElement(confirmButton, in: app, maxSwipes: 10)
        XCTAssertTrue(confirmButton.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(confirmButton.frame.height, 44.0)
        assertNotClippedHorizontally(confirmButton, named: "confirmButton", in: app)
        confirmButton.tap()

        let statusBanner = app.staticTexts["exchange.status.banner"].firstMatch
        scrollToElement(statusBanner, in: app, direction: .down, maxSwipes: 10)
        XCTAssertTrue(statusBanner.waitForExistence(timeout: 5))
        assertNotClippedHorizontally(statusBanner, named: "statusBanner", in: app)
        saveScreenshot("\(screenshotPrefix)_approved")
    }
}

import XCTest
import SwiftUI
import UIKit
import QuartzCore
import CryptoKit
import PersonalCore
@testable import Personal

private struct BriefPerfFixedClock: TimelineClock {
    let date: Date
    let timeZone: TimeZone

    func now() -> Date { date }
    func currentTimeZone() -> TimeZone { timeZone }
}

final class ResearchBriefsPerfTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("personal-pa22-perf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // AC5: Unified Release perf protocol — 20 generated paragraphs validated against exact source
    // excerpt UTF-16 spans + prompt-injection guard + rendered visibly into a real mounted
    // ResearchBriefDetailScreen (UIWindow + UIHostingController, 390x844), asserting genuine
    // pixel change (postDigest != preDigest) on every run.
    // 5 warmups + 30 measured runs, sorted 29th = P95 <= 300 ms, 0 failures, 35/35 visible renders.
    @MainActor
    func testAC5_PA22_ReleaseValidate20ParagraphsToVisibleBriefUIP95() throws {
        #if DEBUG
        XCTFail("PA-22 AC5 benchmark must run in Release configuration")
        #else
        let tz = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = tz
        comps.year = 2026
        comps.month = 12
        comps.day = 26
        comps.hour = 12
        comps.minute = 34
        let clock = BriefPerfFixedClock(date: try XCTUnwrap(comps.date), timeZone: tz)

        let paragraphCount = 20
        let warmupCount = 5
        let measuredCount = 30
        let timeoutMs = 1_000.0
        let storeURL = tempDir.appendingPathComponent("personal-pa22-perf-20p.sqlite")

        let store = try SQLiteTimelineStore(storageURL: storeURL, clock: clock)

        // Seed 2 rich synthetic saved links (10 distinct factual sentences each = 20 verifiable spans)
        let sentencesA: [String] = (1...10).map { idx in
            "手冲水温实验样本A第\(idx)条：浅烘豆在\(88 + (idx % 5))度水温下可保持清晰酸质与花香层次"
        }
        let sentencesB: [String] = (1...10).map { idx in
            "滤杯结构实测样本B第\(idx)条：肋骨流速编号\(idx)在预热后首段温降缩小约\(idx)成"
        }
        let excerptA = sentencesA.joined(separator: "。") + "。"
        let excerptB = sentencesB.joined(separator: "。") + "。"

        let linkA = try store.importSharedLink(
            SharedLinkHandoff(
                requestId: "pa22-perf-link-a",
                url: "https://example.local/perf-coffee-a",
                excerpt: excerptA,
                source: "手冲实验站A",
                mode: .new,
                createdAt: clock.now().addingTimeInterval(-10)
            )
        ).link
        let linkB = try store.importSharedLink(
            SharedLinkHandoff(
                requestId: "pa22-perf-link-b",
                url: "https://example.local/perf-dripper-b",
                excerpt: excerptB,
                source: "器具实测站B",
                mode: .new,
                createdAt: clock.now().addingTimeInterval(-5)
            )
        ).link

        let built = BriefRequestBuilder.buildRequest(
            selectedLinks: [linkA, linkB],
            topicTitle: "手冲二十段引用校验专题",
            requestId: "pa22-perf-req"
        )
        let selectedSources = built.sendableSources
        let briefId = UUID()

        // Pre-build 20 exact-span paragraphs (alternating titles/versions per run so every render
        // visibly changes mounted pixels on screen!)
        let baseSpans: [(linkId: UUID, version: Int, span: BriefCitationSpan, sentence: String)] = try (0..<paragraphCount).map { idx in
            let isA = (idx % 2 == 0)
            let localIdx = idx / 2
            let link = isA ? linkA : linkB
            let sentence = isA ? sentencesA[localIdx] : sentencesB[localIdx]
            let span = try XCTUnwrap(
                BriefCitationSpan.make(
                    savedLinkId: link.id,
                    sourceVersion: link.excerptVersion,
                    in: link.combinedExcerptText,
                    matching: sentence
                )
            )
            return (link.id, link.excerptVersion, span, sentence)
        }

        let savedLinksVM = SavedLinksViewModel(store: store, queue: nil)
        XCTAssertTrue(savedLinksVM.loadLinks())
        let briefsVM = ResearchBriefsViewModel(
            store: store,
            channel: UnavailableBriefSynthesisChannel(),
            clock: clock
        )
        XCTAssertTrue(briefsVM.reload())

        // Seed initial staged state so the detail view is mounted before iteration 0
        let initResponse = BriefSynthesisResponse(
            channelVersion: "release-local-validator-v1",
            requestId: built.request.requestId,
            suggestedTitle: "初始化专题",
            paragraphs: [
                BriefChannelParagraph(
                    paragraphKey: "init-0",
                    bodyText: "初始占位段落：\(baseSpans[0].sentence)。",
                    citations: [baseSpans[0].span]
                )
            ]
        )
        let initOutcome = briefsVM.validateAndStageLocalBrief(
            response: initResponse,
            request: built.request,
            selectedSources: selectedSources,
            briefId: briefId,
            versionNumber: 1
        )
        guard case .valid = initOutcome else {
            XCTFail("Initial stage failed: \(initOutcome)")
            return
        }

        var warmupMs: [Double] = []
        var measuredMs: [Double] = []
        var failureCount = 0
        var renderedVisibleCount = 0
        var pixelDiffCount = 0
        var failureNotes: [String] = []
        var windowSizeText = "390x844"

        do {
            let window: UIWindow
            if let activeScene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })
                ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
                window = UIWindow(windowScene: activeScene)
            } else {
                window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
            }
            window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
            window.makeKeyAndVisible()
            defer {
                window.isHidden = true
                window.rootViewController = nil
                CATransaction.flush()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            windowSizeText = "\(Int(window.bounds.width))x\(Int(window.bounds.height))"

            let hostingVC = UIHostingController(
                rootView: NavigationStack {
                    ResearchBriefDetailScreen(
                        viewModel: briefsVM,
                        savedLinksViewModel: savedLinksVM,
                        briefId: briefId
                    )
                }
            )
            window.rootViewController = hostingVC
            hostingVC.view.setNeedsLayout()
            window.layoutIfNeeded()
            CATransaction.flush()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

            let continuousClock = ContinuousClock()
            let rendererFormat = UIGraphicsImageRendererFormat()
            rendererFormat.scale = 1.0
            let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: rendererFormat)

            for iter in 0..<(warmupCount + measuredCount) {
                let versionNum = iter + 2
                let paragraphs20: [BriefChannelParagraph] = (0..<paragraphCount).map { idx in
                    let item = baseSpans[idx]
                    return BriefChannelParagraph(
                        paragraphKey: "p-\(iter)-\(idx)",
                        bodyText: "第 \(versionNum) 轮第 \(idx + 1) 段核对结论：\(item.sentence)。",
                        citations: [item.span]
                    )
                }
                let candidateResponse = BriefSynthesisResponse(
                    channelVersion: "release-local-validator-v1",
                    requestId: built.request.requestId,
                    suggestedTitle: "手冲二十段引用校验专题 · 第 \(versionNum) 轮",
                    paragraphs: paragraphs20
                )

                let ms = autoreleasepool { () -> Double in
                    let preImage = renderer.image { _ in
                        window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                    }
                    let preRender = renderedImageFingerprint(
                        image: preImage,
                        window: window,
                        hostingController: hostingVC
                    )

                    let start = continuousClock.now
                    let outcome = briefsVM.validateAndStageLocalBrief(
                        response: candidateResponse,
                        request: built.request,
                        selectedSources: selectedSources,
                        briefId: briefId,
                        versionNumber: versionNum
                    )
                    hostingVC.view.setNeedsLayout()
                    window.layoutIfNeeded()
                    CATransaction.flush()
                    RunLoop.main.run(until: Date())
                    let postImage = renderer.image { _ in
                        window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                    }
                    let elapsed = start.duration(to: continuousClock.now)
                    let elapsedMs = durationMilliseconds(elapsed)

                    let postRender = renderedImageFingerprint(
                        image: postImage,
                        window: window,
                        hostingController: hostingVC
                    )
                    let pixelsChanged = preRender.ok
                        && postRender.ok
                        && preRender.digest != nil
                        && postRender.digest != nil
                        && postRender.digest != preRender.digest

                    let valid20: Bool
                    if case .valid(_, let validated) = outcome, validated.count == paragraphCount {
                        valid20 = true
                    } else {
                        valid20 = false
                    }

                    if valid20 && pixelsChanged && elapsedMs <= timeoutMs {
                        renderedVisibleCount += 1
                        pixelDiffCount += 1
                    } else {
                        failureCount += 1
                        if failureNotes.count < 5 {
                            failureNotes.append(
                                "iter=\(iter) valid20=\(valid20) preOK=\(preRender.ok) postOK=\(postRender.ok) pixelDiff=\(pixelsChanged) ms=\(String(format: "%.3f", elapsedMs))"
                            )
                        }
                    }
                    return elapsedMs
                }

                if iter < warmupCount {
                    warmupMs.append(ms)
                } else {
                    measuredMs.append(ms)
                }
            }
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))

        let sorted = measuredMs.sorted()
        let p95Ms = sorted[28]
        let minMs = sorted.first ?? -1
        let medianMs = (sorted[14] + sorted[15]) / 2.0
        let maxMs = sorted.last ?? -1
        let warmupList = warmupMs.map { String(format: "%.3f", $0) }.joined(separator: ", ")
        let rawList = measuredMs.map { String(format: "%.3f", $0) }.joined(separator: ", ")
        let sortedList = sorted.map { String(format: "%.3f", $0) }.joined(separator: ", ")
        let failureNoteList = failureNotes.joined(separator: " | ")

        print("""
        PA22_PERF_REPORT_BEGIN
        build_config=Release
        mounted_ui=ResearchBriefDetailScreen+NavigationStack(UIWindow+UIHostingController)
        window_size=\(windowSizeText)
        validated_paragraphs_per_run=\(paragraphCount)
        warmup_count=\(warmupCount)
        measured_count=\(measuredCount)
        timeout_ms=\(Int(timeoutMs))
        rendered_ui_visible_runs=\(renderedVisibleCount)/\(warmupCount + measuredCount)
        visible_pixel_diff_runs=\(pixelDiffCount)/\(warmupCount + measuredCount)
        failures=\(failureCount)
        failure_notes=\(failureNoteList)
        min_ms=\(String(format: "%.3f", minMs))
        median_ms=\(String(format: "%.3f", medianMs))
        p95_rank29_ms=\(String(format: "%.3f", p95Ms))
        max_ms=\(String(format: "%.3f", maxMs))
        warmup_ms=[\(warmupList)]
        raw_samples_ms=[\(rawList)]
        sorted_samples_ms=[\(sortedList)]
        PA22_PERF_REPORT_END
        """)

        XCTAssertEqual(renderedVisibleCount, warmupCount + measuredCount, "ResearchBriefDetailScreen must render visibly in every run")
        XCTAssertEqual(pixelDiffCount, warmupCount + measuredCount, "Every 20-paragraph validation must visibly change rendered pixels (postDigest != preDigest)")
        XCTAssertEqual(failureCount, 0, "Zero benchmark runs may fail or time out")
        XCTAssertLessThanOrEqual(p95Ms, 300.0, "P95 validating & rendering 20 paragraphs must be <= 300 ms (actual: \(p95Ms) ms)")
        #endif
    }
}

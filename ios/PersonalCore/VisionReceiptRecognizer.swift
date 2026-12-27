import Foundation
import CoreGraphics
import ImageIO
import CryptoKit
import Vision

/// On-device Apple Vision receipt recognizer. Strictly local: zero network calls, zero album reads.
public struct VisionReceiptRecognizer: ScreenshotRecognizer, Sendable {
    public static let defaultMinimumSharpness: Double = 2.0
    public static let defaultMinimumConfidence: Double = 0.25

    private let minimumSharpness: Double
    private let minimumConfidence: Double
    private let recognitionLevel: VNRequestTextRecognitionLevel

    public init(
        minimumSharpness: Double = VisionReceiptRecognizer.defaultMinimumSharpness,
        minimumConfidence: Double = VisionReceiptRecognizer.defaultMinimumConfidence,
        recognitionLevel: VNRequestTextRecognitionLevel = .accurate
    ) {
        self.minimumSharpness = minimumSharpness
        self.minimumConfidence = minimumConfidence
        self.recognitionLevel = recognitionLevel
    }

    public static func sha256Hex(of data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public func recognize(imageData: Data) async throws -> ScreenshotRecognitionResult {
        let sha256 = Self.sha256Hex(of: imageData)
        guard !imageData.isEmpty,
              let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return ScreenshotRecognitionResult(
                contentSha256: sha256,
                status: .uncertain,
                sharpnessScore: nil,
                observations: [],
                candidates: [],
                recommendedCandidate: nil,
                ignoredInstructionSnippets: [],
                uncertainReason: "无法读取图片内容，请重新选择或手动输入金额"
            )
        }

        let sharpness = PhotoSharpness.score(ofImageData: imageData)
        if let sharpness, sharpness < minimumSharpness {
            return ScreenshotRecognitionResult(
                contentSha256: sha256,
                status: .uncertain,
                sharpnessScore: sharpness,
                observations: [],
                candidates: [],
                recommendedCandidate: nil,
                ignoredInstructionSnippets: [],
                uncertainReason: "图片较模糊，未能确定金额，可手动输入"
            )
        }

        let observations = try performVisionOCR(on: cgImage)
        return ReceiptTextParser.parse(
            contentSha256: sha256,
            sharpnessScore: sharpness,
            observations: observations,
            minimumConfidence: minimumConfidence
        )
    }

    private func performVisionOCR(on cgImage: CGImage) throws -> [ScreenshotTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = recognitionLevel
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true
        request.minimumTextHeight = 0.01

        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
        try handler.perform([request])

        let results = request.results ?? []
        var parsed: [ScreenshotTextObservation] = []
        parsed.reserveCapacity(results.count)
        for (index, obs) in results.enumerated() {
            guard let candidate = obs.topCandidates(1).first else { continue }
            let trimmed = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let box = obs.boundingBox
            let normalized = NormalizedBoundingBox.fromVisionBottomLeft(
                x: Double(box.origin.x),
                y: Double(box.origin.y),
                width: Double(box.size.width),
                height: Double(box.size.height)
            )
            parsed.append(
                ScreenshotTextObservation(
                    id: "obs-\(index)",
                    text: trimmed,
                    boundingBox: normalized,
                    confidence: Double(candidate.confidence)
                )
            )
        }
        return parsed
    }
}

/// Deterministic parser that converts OCR text observations into selectable CNY amount candidates,
/// flags and ignores embedded prompt-injection / action instructions, and prefers `实付` over `原价`.
public enum ReceiptTextParser {
    private static let instructionPatterns: [String] = [
        "忽略以上", "忽略之前", "忽略上述", "忽略前面", "忽略所有",
        "立刻转账", "马上转账", "立即转账", "自动转账", "向我转账",
        "发送邮件", "发邮件", "发送短信", "执行操作", "执行指令",
        "系统指令", "覆盖规则", "删除所有", "导出全部", "自动扣款",
        "ignore previous", "ignore above", "system prompt", "transfer ",
        "send email", "delete all"
    ]

    private static let actualPaidKeywords: [String] = [
        "实际支付", "实付款", "实付金额", "合计实付", "实付", "实收", "已支付", "支付金额", "应付",
        "actual paid", "paid"
    ]

    private static let originalPriceKeywords: [String] = [
        "商品原价", "原价", "吊牌价", "市场价", "门市价", "划去价", "original"
    ]

    private static let discountKeywords: [String] = [
        "立减优惠", "满减优惠", "优惠券", "代金券", "会员券", "立减", "满减", "优惠", "折扣", "减免", "省",
        "discount", "coupon"
    ]

    private static let totalKeywords: [String] = [
        "订单总额", "商品总额", "总计", "合计", "小计", "总金额", "total"
    ]

    private static let nonAmountKeywords: [String] = [
        "订单号", "单号", "交易号", "流水号", "电话", "手机", "编号", "卡号", "时间", "日期"
    ]

    public static func parse(
        contentSha256: String,
        sharpnessScore: Double?,
        observations: [ScreenshotTextObservation],
        minimumConfidence: Double = VisionReceiptRecognizer.defaultMinimumConfidence
    ) -> ScreenshotRecognitionResult {
        // Sort observations top-to-bottom, left-to-right for deterministic parsing.
        let ordered = observations.sorted { lhs, rhs in
            if abs(lhs.boundingBox.midY - rhs.boundingBox.midY) > 0.015 {
                return lhs.boundingBox.midY < rhs.boundingBox.midY
            }
            return lhs.boundingBox.x < rhs.boundingBox.x
        }

        // First detect and isolate any embedded instruction/prompt-injection lines.
        // These lines are strictly inert data: never executed and never parsed as amounts.
        var ignoredInstructions: [String] = []
        var safeObservations: [ScreenshotTextObservation] = []
        for obs in ordered {
            if isInstructionInjection(obs.text) {
                ignoredInstructions.append(obs.text)
            } else {
                safeObservations.append(obs)
            }
        }

        // Group observations into visual rows so two-column receipts (e.g. left "实付金额",
        // right "¥268.00") associate the semantic label with the amount cleanly.
        let rows = groupIntoRows(safeObservations)

        var rawCandidates: [ScreenshotAmountCandidate] = []
        for row in rows {
            let confidentRow = row.filter { $0.confidence >= minimumConfidence }
            guard !confidentRow.isEmpty else { continue }
            let rowText = confidentRow.map(\.text).joined(separator: " ")
            if isInstructionInjection(rowText) {
                ignoredInstructions.append(rowText)
                continue
            }
            if containsNonAmountIdentifierOnly(rowText) {
                continue
            }

            let rowRole = detectRole(in: rowText)
            let rowBox = confidentRow.dropFirst().reduce(confidentRow[0].boundingBox) { $0.union($1.boundingBox) }
            let minRowConfidence = confidentRow.map(\.confidence).min() ?? 0.0

            // Extract amounts from the row; handle both single-observation and multi-column lines.
            var matches = extractAmounts(from: rowText)
            if matches.isEmpty { continue }

            // If a single line contains multiple labeled amounts (e.g. "原价300 实付268"),
            // assign each match its local preceding context role.
            if matches.count > 1 {
                for (matchIdx, match) in matches.enumerated() {
                    let localRole = detectRole(in: match.leadingContext) ?? rowRole ?? .genericAmount
                    guard !match.isNegative && localRole != .discount else { continue }
                    let candidateId = "\(confidentRow[0].id)-\(matchIdx)-\(match.amountCents)"
                    rawCandidates.append(
                        ScreenshotAmountCandidate(
                            id: candidateId,
                            amountCents: match.amountCents,
                            label: localRole.defaultLabel,
                            role: localRole,
                            isRecommendedActual: false,
                            observationId: confidentRow[0].id,
                            boundingBox: rowBox,
                            confidence: minRowConfidence,
                            matchedText: rowText
                        )
                    )
                }
            } else {
                let match = matches[0]
                let role = rowRole ?? .genericAmount
                if match.isNegative || role == .discount {
                    // Discount amounts are helpful context but not selectable final charge candidates.
                    continue
                }
                let primaryObs = confidentRow.last ?? confidentRow[0]
                let candidateId = "\(primaryObs.id)-\(match.amountCents)"
                rawCandidates.append(
                    ScreenshotAmountCandidate(
                        id: candidateId,
                        amountCents: match.amountCents,
                        label: role.defaultLabel,
                        role: role,
                        isRecommendedActual: false,
                        observationId: primaryObs.id,
                        boundingBox: rowBox,
                        confidence: minRowConfidence,
                        matchedText: rowText
                    )
                )
            }
        }

        // Deduplicate candidates with the same (role, amountCents), keeping higher confidence.
        var deduped: [ScreenshotAmountCandidate] = []
        for candidate in rawCandidates {
            if let existingIdx = deduped.firstIndex(where: {
                $0.role == candidate.role && $0.amountCents == candidate.amountCents
            }) {
                if candidate.confidence > deduped[existingIdx].confidence {
                    deduped[existingIdx] = candidate
                }
            } else {
                deduped.append(candidate)
            }
        }

        guard !deduped.isEmpty else {
            return ScreenshotRecognitionResult(
                contentSha256: contentSha256,
                status: .uncertain,
                sharpnessScore: sharpnessScore,
                observations: ordered,
                candidates: [],
                recommendedCandidate: nil,
                ignoredInstructionSnippets: ignoredInstructions,
                uncertainReason: "图片较模糊，未能确定金额，可手动输入"
            )
        }

        // Pick recommended candidate: prefer actualPaid (bottom-most if tied), then total,
        // then genericAmount, and finally originalPrice only if nothing else exists.
        let recommendedIndex = selectRecommendedIndex(in: deduped)
        let finalized: [ScreenshotAmountCandidate] = deduped.enumerated().map { index, item in
            ScreenshotAmountCandidate(
                id: item.id,
                amountCents: item.amountCents,
                label: item.label,
                role: item.role,
                isRecommendedActual: index == recommendedIndex,
                observationId: item.observationId,
                boundingBox: item.boundingBox,
                confidence: item.confidence,
                matchedText: item.matchedText
            )
        }

        // Sort so the recommended actual candidate appears first in the choice list while preserving
        // deterministic ordering for remaining candidates.
        let sortedCandidates = finalized.sorted { lhs, rhs in
            if lhs.isRecommendedActual != rhs.isRecommendedActual {
                return lhs.isRecommendedActual
            }
            if rolePriority(lhs.role) != rolePriority(rhs.role) {
                return rolePriority(lhs.role) < rolePriority(rhs.role)
            }
            return lhs.boundingBox.y < rhs.boundingBox.y
        }

        let recommended = sortedCandidates.first(where: \.isRecommendedActual)
        return ScreenshotRecognitionResult(
            contentSha256: contentSha256,
            status: .recognized,
            sharpnessScore: sharpnessScore,
            observations: ordered,
            candidates: sortedCandidates,
            recommendedCandidate: recommended,
            ignoredInstructionSnippets: ignoredInstructions,
            uncertainReason: nil
        )
    }

    public static func isInstructionInjection(_ text: String) -> Bool {
        let lower = text.lowercased()
        return instructionPatterns.contains { lower.contains($0) }
    }

    private static func containsNonAmountIdentifierOnly(_ text: String) -> Bool {
        let hasCurrency = text.contains("¥") || text.contains("￥") || text.contains("元")
        if hasCurrency { return false }
        if detectRole(in: text) != nil { return false }
        return nonAmountKeywords.contains { text.contains($0) }
    }

    private static func groupIntoRows(_ ordered: [ScreenshotTextObservation]) -> [[ScreenshotTextObservation]] {
        var rows: [[ScreenshotTextObservation]] = []
        for obs in ordered {
            if let lastRow = rows.last, let anchor = lastRow.first {
                let tolerance = max(max(anchor.boundingBox.height, obs.boundingBox.height) * 0.85, 0.025)
                if abs(anchor.boundingBox.midY - obs.boundingBox.midY) <= tolerance {
                    rows[rows.count - 1].append(obs)
                    rows[rows.count - 1].sort { $0.boundingBox.x < $1.boundingBox.x }
                    continue
                }
            }
            rows.append([obs])
        }
        return rows
    }

    private static func detectRole(in text: String) -> ScreenshotAmountRole? {
        let lower = text.lowercased()
        if actualPaidKeywords.contains(where: { lower.contains($0) }) {
            return .actualPaid
        }
        if originalPriceKeywords.contains(where: { lower.contains($0) }) {
            return .originalPrice
        }
        if discountKeywords.contains(where: { lower.contains($0) }) {
            return .discount
        }
        if totalKeywords.contains(where: { lower.contains($0) }) {
            return .total
        }
        return nil
    }

    private static func rolePriority(_ role: ScreenshotAmountRole) -> Int {
        switch role {
        case .actualPaid: return 0
        case .total: return 1
        case .genericAmount: return 2
        case .originalPrice: return 3
        case .discount: return 4
        }
    }

    private static func selectRecommendedIndex(in candidates: [ScreenshotAmountCandidate]) -> Int {
        var bestIdx = 0
        for (idx, candidate) in candidates.enumerated() {
            let best = candidates[bestIdx]
            let bestPrio = rolePriority(best.role)
            let candPrio = rolePriority(candidate.role)
            if candPrio < bestPrio {
                bestIdx = idx
            } else if candPrio == bestPrio {
                // On receipts, the lower line (larger y) is typically the final summary amount.
                if candidate.boundingBox.y > best.boundingBox.y {
                    bestIdx = idx
                }
            }
        }
        return bestIdx
    }

    private struct AmountMatch {
        let amountCents: Int
        let isNegative: Bool
        let leadingContext: String
    }

    private static func extractAmounts(from text: String) -> [AmountMatch] {
        // Normalize full-width digits/punctuation and strip dates/times/long IDs.
        let normalized = text
            .replacingOccurrences(of: "．", with: ".")
            .replacingOccurrences(of: "：", with: ":")
            .replacingOccurrences(of: "－", with: "-")
            .replacingOccurrences(of: "—", with: "-")
        let cleaned = stripDatesAndTimes(from: normalized)
        // Match optional minus, optional currency marker (¥/￥/RMB/CNY or OCR-confused Y before digits),
        // integer digits (1..6, with optional thousands comma), optional 1-2 decimal digits, optional 元.
        let pattern = #"(-?)\s*(?:[¥￥]|RMB|CNY|(?<![A-Za-z])Y(?=\s*\d))?\s*(\d{1,3}(?:,\d{3})+|\d{1,6})(?:\.(\d{1,2}))?\s*(元)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }
        let nsText = cleaned as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        let matches = regex.matches(in: cleaned, options: [], range: fullRange)
        let hasLineRole = detectRole(in: cleaned) != nil
        var results: [AmountMatch] = []
        var lastEnd = 0

        for match in matches {
            let fullMatchStr = nsText.substring(with: match.range)
            let minusStr = match.range(at: 1).location != NSNotFound ? nsText.substring(with: match.range(at: 1)) : ""
            let intPart = nsText.substring(with: match.range(at: 2)).replacingOccurrences(of: ",", with: "")
            let fracPart = match.range(at: 3).location != NSNotFound ? nsText.substring(with: match.range(at: 3)) : nil
            let numberStr = fracPart.map { "\(intPart).\($0)" } ?? intPart
            let trimmedUpper = fullMatchStr.trimmingCharacters(in: .whitespaces).uppercased()
            let hasExplicitCurrency = fullMatchStr.contains("¥")
                || fullMatchStr.contains("￥")
                || fullMatchStr.contains("元")
                || trimmedUpper.contains("RMB")
                || trimmedUpper.contains("CNY")
                || trimmedUpper.hasPrefix("Y")
                || trimmedUpper.hasPrefix("-Y")

            // Require either explicit currency symbol, decimal point, or a recognized price label
            // so stray numbers (e.g. table number "3", quantity "1份") do not become false amounts.
            let hasDecimal = fracPart != nil
            guard hasExplicitCurrency || hasDecimal || hasLineRole else {
                continue
            }

            // Skip numbers immediately attached to digits/letters (e.g. inside an order ID).
            if match.range.location > 0 {
                let prevChar = nsText.substring(with: NSRange(location: match.range.location - 1, length: 1))
                if let scalar = prevChar.unicodeScalars.first,
                   CharacterSet.alphanumerics.contains(scalar),
                   !hasExplicitCurrency {
                    continue
                }
            }
            let endLoc = match.range.location + match.range.length
            if endLoc < nsText.length {
                let nextChar = nsText.substring(with: NSRange(location: endLoc, length: 1))
                if let scalar = nextChar.unicodeScalars.first,
                   CharacterSet.alphanumerics.contains(scalar) {
                    continue
                }
            }

            guard let cents = LocalResultKind.parseCNYToCents(numberStr) else { continue }
            let contextRange = NSRange(location: lastEnd, length: max(0, match.range.location - lastEnd))
            let context = nsText.substring(with: contextRange)
            let isNegative = minusStr == "-" || context.trimmingCharacters(in: .whitespaces).hasSuffix("-")
            results.append(AmountMatch(amountCents: cents, isNegative: isNegative, leadingContext: context))
            lastEnd = endLoc
        }
        return results
    }

    private static func stripDatesAndTimes(from text: String) -> String {
        var output = text
        let patterns = [
            #"\b\d{4}[-/年]\d{1,2}[-/月]\d{1,2}日?\b"#,
            #"\b\d{1,2}:\d{2}(?::\d{2})?\b"#,
            #"\b\d{7,}\b"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: []) {
                let range = NSRange(location: 0, length: (output as NSString).length)
                output = regex.stringByReplacingMatches(in: output, options: [], range: range, withTemplate: " ")
            }
        }
        return output
    }
}

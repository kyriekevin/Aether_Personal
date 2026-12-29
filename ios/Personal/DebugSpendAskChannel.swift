#if DEBUG
import Foundation
import PersonalCore

/// DEBUG-only deterministic intent channel double for simulator UI tests and local demos.
/// NEVER compiled into Release binaries and makes ZERO network calls.
enum DebugSpendAskMode: String, Sendable {
    case deterministic = "deterministic"
    case timeout = "timeout"
}

struct DebugSpendAskChannel: SpendAskIntentChannel {
    let mode: DebugSpendAskMode
    var channelVersion: String { "debug-ask-\(mode.rawValue)-v1" }
    var isAvailable: Bool { true }

    func parseIntent(_ request: SpendAskIntentRequest) async throws -> SpendAskIntentResponse {
        switch mode {
        case .timeout:
            try await Task.sleep(for: .seconds(30))
            throw SpendAskIntentChannelError.timedOut
        case .deterministic:
            return buildDeterministicResponse(for: request)
        }
    }

    private func buildDeterministicResponse(for request: SpendAskIntentRequest) -> SpendAskIntentResponse {
        let q = request.question.trimmingCharacters(in: .whitespacesAndNewlines)

        if SpendAskIntentValidator.containsForbiddenSQL(q) {
            return SpendAskIntentResponse(
                channelVersion: channelVersion,
                requestId: request.requestId,
                resolution: .unsupported(reason: "禁止自由 SQL 查询"),
                attemptedFreeFormSQL: q
            )
        }

        let lowered = q.lowercased()
        let outOfScopeMarkers = ["股票", "投资", "基金", "理财建议", "买什么股", "sql", "写代码", "执行代码", "运行脚本"]
        if outOfScopeMarkers.contains(where: { lowered.contains($0) }) {
            return SpendAskIntentResponse(
                channelVersion: channelVersion,
                requestId: request.requestId,
                resolution: .unsupported(
                    reason: "仅支持限定时间范围内的消费统计与凭证核对，不支持投资建议、股票分析或任意代码/SQL 查询"
                )
            )
        }

        if SpendAskIntentValidator.isAmbiguousTimeQuestion(q) {
            return SpendAskIntentResponse(
                channelVersion: channelVersion,
                requestId: request.requestId,
                resolution: .needsClarification(
                    prompt: "“\(q)”时间范围不明确，请先选择要统计的区间",
                    options: SpendAskClarificationOption.defaultWindowOptions
                )
            )
        }

        if q.contains("本周") || q.contains("这周") || q.contains("这一周") || q.contains("本星期") || q.contains("这星期") {
            return SpendAskIntentResponse(
                channelVersion: channelVersion,
                requestId: request.requestId,
                resolution: .resolved(metric: .spendTotal, windowKind: .thisWeek)
            )
        }

        if q.contains("上周") || q.contains("上一周") || q.contains("上星期") {
            return SpendAskIntentResponse(
                channelVersion: channelVersion,
                requestId: request.requestId,
                resolution: .resolved(metric: .spendTotal, windowKind: .lastWeek)
            )
        }

        if q.contains("本月") || q.contains("这个月") || q.contains("这一月") {
            return SpendAskIntentResponse(
                channelVersion: channelVersion,
                requestId: request.requestId,
                resolution: .resolved(metric: .spendTotal, windowKind: .thisMonth)
            )
        }

        if q.contains("11月") || q.contains("十一月") {
            return SpendAskIntentResponse(
                channelVersion: channelVersion,
                requestId: request.requestId,
                resolution: .resolved(
                    metric: .spendTotal,
                    windowKind: .customRange,
                    customStartDayISO: "2026-11-01",
                    customEndDayInclusiveISO: "2026-11-30"
                )
            )
        }

        return SpendAskIntentResponse(
            channelVersion: channelVersion,
            requestId: request.requestId,
            resolution: .needsClarification(
                prompt: "未识别出具体时间范围，请先选择要统计的区间",
                options: SpendAskClarificationOption.defaultWindowOptions
            )
        )
    }
}
#endif

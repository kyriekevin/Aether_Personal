#if DEBUG
import Foundation
import PersonalCore

/// DEBUG-only deterministic preference suggestion double for simulator UI tests and demos.
/// NEVER compiled into Release builds and makes ZERO network calls.
enum DebugPreferenceSuggestionMode: String, Sendable {
    case deterministic = "deterministic"
    case timeout = "timeout"
}

struct DebugPreferenceSuggestionChannel: PreferenceSuggestionChannel {
    let mode: DebugPreferenceSuggestionMode
    var channelVersion: String { "debug-memory-\(mode.rawValue)-v1" }
    var isAvailable: Bool { true }

    func suggest(_ request: PreferenceScopedSuggestionRequest) async throws -> PreferenceScopedSuggestionResponse {
        switch mode {
        case .timeout:
            try await Task.sleep(for: .seconds(30))
            throw PreferenceSuggestionChannelError.timedOut
        case .deterministic:
            return buildDeterministicResponse(for: request)
        }
    }

    private func buildDeterministicResponse(
        for request: PreferenceScopedSuggestionRequest
    ) -> PreferenceScopedSuggestionResponse {
        let appliedValues = request.appliedPreferences.map(\.valueText)
        let suggestion: String

        if appliedValues.isEmpty {
            switch request.scope {
            case .travel:
                suggestion = "通用旅行建议：未携带个人偏好，建议提前值机按空座情况选择座位。"
            case .dining:
                suggestion = "通用餐饮建议：未携带个人偏好，可按同行人数预订常规餐位。"
            case .work:
                suggestion = "通用工作建议：未携带个人偏好，可按常规时段安排日程。"
            case .spend:
                suggestion = "通用消费建议：未携带个人偏好，可按常规预算核对。"
            case .general:
                suggestion = "通用日常建议：未携带个人偏好，按常规安排即可。"
            }
        } else {
            let joined = appliedValues.joined(separator: "、")
            if request.scope == .travel && joined.contains("走道") {
                suggestion = "旅行建议（已应用偏好：\(joined)）：优先为你筛选靠走道座位，方便起身出入。"
            } else if request.scope == .travel && (joined.contains("窗边") || joined.contains("靠窗")) {
                suggestion = "旅行建议（已应用偏好：\(joined)）：优先为你筛选靠窗座位，旅途更安静。"
            } else {
                suggestion = "\(request.scope.displayTitle)建议（已应用偏好：\(joined)）：已仅在「\(request.scope.displayTitle)」范围内应用以上偏好。"
            }
        }

        return PreferenceScopedSuggestionResponse(
            protocolVersion: request.protocolVersion,
            channelVersion: channelVersion,
            requestId: request.requestId,
            scope: request.scope,
            memoryEpoch: request.memoryEpoch,
            privacyWipeEpoch: request.privacyWipeEpoch,
            suggestionText: suggestion,
            referencedPreferenceIds: request.appliedPreferences.map(\.preferenceId)
        )
    }
}
#endif

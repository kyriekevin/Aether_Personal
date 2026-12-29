import Foundation
import CryptoKit

public enum PreferenceContextAssembler {
    public static func normalizedFingerprint(for valueText: String) -> String {
        valueText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }

    public static func sha256Hex(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Assembles the minimal sanitized scoped request strictly from active, non-expired,
    /// in-scope preferences queried from the scope index.
    public static func buildScopedRequest(
        requestId: String = UUID().uuidString,
        scope: PreferenceScope,
        prompt: String,
        localToday: EventCalendarDay,
        memoryEpoch: Int64,
        privacyWipeEpoch: Int64,
        indexedItems: [PreferenceContextItem],
        totalStoredPreferences: Int,
        isInjectionEnabled: Bool = true
    ) -> PreferenceScopedSuggestionRequest {
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectivePrompt = trimmedPrompt.isEmpty ? scope.defaultPrompt : trimmedPrompt

        // Defense-in-depth filter even on already-indexed rows:
        // strictly enforce rollback toggle, scope match, and non-expiration on localToday.
        let eligible: [PreferenceContextItem]
        if isInjectionEnabled {
            eligible = indexedItems.filter { item in
                guard item.scope == scope else { return false }
                if let expISO = item.expiresOnDayISO {
                    guard let expDay = EventCalendarDay(strictISOString: expISO),
                          expDay >= localToday else {
                        return false
                    }
                }
                return true
            }
        } else {
            eligible = []
        }

        let excludedCount = max(0, totalStoredPreferences - eligible.count)
        return PreferenceScopedSuggestionRequest(
            protocolVersion: PreferenceMemoryProtocol.currentVersion,
            requestId: requestId,
            scope: scope,
            prompt: effectivePrompt,
            localTodayISO: localToday.isoString,
            memoryEpoch: memoryEpoch,
            privacyWipeEpoch: privacyWipeEpoch,
            appliedPreferences: eligible,
            excludedPreferenceCount: excludedCount
        )
    }

    /// Computes a deterministic before-vs-after diff between two sanitized request snapshots.
    public static func diff(before: PreferenceSuggestionRun, after: PreferenceSuggestionRun) -> PreferenceContextDiff {
        let beforeValues = before.appliedPreferences.map(\.valueText)
        let afterValues = after.appliedPreferences.map(\.valueText)
        let beforeSet = Set(beforeValues)
        let afterSet = Set(afterValues)

        let added = afterValues.filter { !beforeSet.contains($0) }
        let removed = beforeValues.filter { !afterSet.contains($0) }
        let unchanged = afterValues.filter { beforeSet.contains($0) }

        return PreferenceContextDiff(
            beforeStage: before.stageLabel,
            afterStage: after.stageLabel,
            beforeScope: before.scope,
            afterScope: after.scope,
            addedValues: added,
            removedValues: removed,
            unchangedValues: unchanged,
            beforePayloadJSON: before.sanitizedPayloadJSON,
            afterPayloadJSON: after.sanitizedPayloadJSON
        )
    }

    /// Validates that a channel response matches the exact request, protocol, scope, epochs,
    /// current local calendar day expiration, and never references any preference ID not authorized in `request`.
    public static func validateResponse(
        _ response: PreferenceScopedSuggestionResponse,
        for request: PreferenceScopedSuggestionRequest,
        currentLocalToday: EventCalendarDay? = nil
    ) throws -> PreferenceScopedSuggestionResponse {
        guard response.protocolVersion == request.protocolVersion else {
            throw PreferenceSuggestionChannelError.malformedOutput("protocol_version_mismatch")
        }
        guard response.requestId == request.requestId else {
            throw PreferenceSuggestionChannelError.malformedOutput("request_id_mismatch")
        }
        guard response.scope == request.scope else {
            throw PreferenceSuggestionChannelError.malformedOutput("scope_mismatch")
        }
        guard response.memoryEpoch == request.memoryEpoch,
              response.privacyWipeEpoch == request.privacyWipeEpoch else {
            throw PreferenceSuggestionChannelError.malformedOutput("stale_epoch")
        }
        if let effectiveToday = currentLocalToday ?? EventCalendarDay(strictISOString: request.localTodayISO) {
            for item in request.appliedPreferences {
                if let expISO = item.expiresOnDayISO {
                    guard let expDay = EventCalendarDay(strictISOString: expISO),
                          expDay >= effectiveToday else {
                        throw PreferenceSuggestionChannelError.malformedOutput("expired_preference_in_flight")
                    }
                }
            }
        }
        let allowedIds = Set(request.appliedPreferences.map(\.preferenceId))
        guard Set(response.referencedPreferenceIds).isSubset(of: allowedIds) else {
            throw PreferenceSuggestionChannelError.malformedOutput("unauthorized_preference_reference")
        }
        let trimmed = response.suggestionText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw PreferenceSuggestionChannelError.malformedOutput("empty_suggestion")
        }
        return response
    }

    /// Deterministic local candidate detector for everyday Chinese preference statements in a note.
    /// NEVER auto-approves; returns candidates strictly for explicit user confirmation.
    public static func detectCandidates(in rawText: String) -> [PreferenceDetectedCandidate] {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let separators = CharacterSet(charactersIn: "，,。！？!?\n；;")
        let clauses = trimmed
            .components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let markers = ["喜欢", "偏好", "习惯", "更爱", "不吃", "忌口", "常选"]
        var results: [PreferenceDetectedCandidate] = []
        var seenFingerprints: Set<String> = []

        for clause in clauses {
            for marker in markers {
                guard let range = clause.range(of: marker) else { continue }
                let phrase = String(clause[range.lowerBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard phrase.count >= 3, phrase.count <= 40 else { continue }
                let fp = normalizedFingerprint(for: phrase)
                guard !seenFingerprints.contains(fp) else { continue }
                seenFingerprints.insert(fp)
                results.append(
                    PreferenceDetectedCandidate(
                        valueText: phrase,
                        suggestedScope: inferScopeIfMatched(from: clause) ?? inferScope(from: trimmed),
                        sourceQuote: clause
                    )
                )
                break
            }
        }
        return results
    }

    public static func inferScopeIfMatched(from text: String) -> PreferenceScope? {
        let travelKeywords = ["飞机", "航班", "高铁", "火车", "窗边", "靠窗", "走道", "过道", "酒店", "旅行", "出差", "机票", "座位"]
        if travelKeywords.contains(where: { text.contains($0) }) {
            return .travel
        }
        let diningKeywords = ["餐厅", "吃饭", "咖啡", "辣", "香菜", "忌口", "不吃", "饮品", "冰美式", "拿铁", "火锅"]
        if diningKeywords.contains(where: { text.contains($0) }) {
            return .dining
        }
        let workKeywords = ["会议", "开会", "工作", "邮件", "周报", "办公", "上午", "下午"]
        if workKeywords.contains(where: { text.contains($0) }) {
            return .work
        }
        let spendKeywords = ["消费", "预算", "记账", "报销", "账单", "花销"]
        if spendKeywords.contains(where: { text.contains($0) }) {
            return .spend
        }
        return nil
    }

    public static func inferScope(from text: String) -> PreferenceScope {
        inferScopeIfMatched(from: text) ?? .general
    }
}

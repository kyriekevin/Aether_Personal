import Foundation

public enum NoteParseProtocol {
    public static let currentVersion: Int = 1
    public static let defaultTimeoutSeconds: TimeInterval = 15.0
}

/// Snapshot of a single existing local result taken when a parse request starts.
/// Any manual add, edit, reject, confirm or undo changes the entry's snapshot so delayed
/// model responses are detected as stale and never overwrite user changes.
public struct LocalResultRevisionSnapshot: Sendable, Equatable, Hashable, Codable {
    public let id: UUID
    public let revision: Int
    public let state: LocalResultState

    public init(id: UUID, revision: Int, state: LocalResultState) {
        self.id = id
        self.revision = revision
        self.state = state
    }

    public init(_ result: LocalResult) {
        self.id = result.id
        self.revision = result.revision
        self.state = result.state
    }

    public static func capture(from results: [LocalResult]) -> [LocalResultRevisionSnapshot] {
        results
            .map(LocalResultRevisionSnapshot.init)
            .sorted { $0.id.uuidString < $1.id.uuidString }
    }
}

/// Captures an entry's current version alongside the revision snapshot of its local results and
/// the store's `privacy_wipe_epoch` so parse requests, responses, receipts and confirmation guards
/// treat them as a single cohesive basis (preventing post-wipe stale responses from resurrecting data).
public struct NoteParseBasis: Sendable, Equatable, Hashable, Codable {
    public let entryVersion: Int
    public let localResultSnapshot: [LocalResultRevisionSnapshot]
    public let privacyWipeEpoch: Int64

    private enum CodingKeys: String, CodingKey {
        case entryVersion
        case localResultSnapshot
        case privacyWipeEpoch
    }

    public init(
        entryVersion: Int = 1,
        localResultSnapshot: [LocalResultRevisionSnapshot] = [],
        privacyWipeEpoch: Int64 = 0
    ) {
        self.entryVersion = entryVersion
        self.localResultSnapshot = localResultSnapshot
        self.privacyWipeEpoch = privacyWipeEpoch
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.entryVersion = try container.decode(Int.self, forKey: .entryVersion)
        self.localResultSnapshot = try container.decode([LocalResultRevisionSnapshot].self, forKey: .localResultSnapshot)
        self.privacyWipeEpoch = try container.decodeIfPresent(Int64.self, forKey: .privacyWipeEpoch) ?? 0
    }

    public static func capture(
        entry: TimelineEntry,
        localResults: [LocalResult],
        privacyWipeEpoch: Int64 = 0
    ) -> NoteParseBasis {
        NoteParseBasis(
            entryVersion: entry.currentVersionNumber,
            localResultSnapshot: LocalResultRevisionSnapshot.capture(from: localResults),
            privacyWipeEpoch: privacyWipeEpoch
        )
    }
}

extension LocalResultState: Codable {}

/// UTF-16 range strictly inside a note's `rawText`, paired with its verified verbatim substring.
public struct NoteParseEvidenceSpan: Sendable, Equatable, Hashable, Codable {
    public let utf16Location: Int
    public let utf16Length: Int
    public let quotedText: String

    public init(utf16Location: Int, utf16Length: Int, quotedText: String) {
        self.utf16Location = utf16Location
        self.utf16Length = utf16Length
        self.quotedText = quotedText
    }

    /// Creates an exact UTF-16 evidence span for the first occurrence of `substring` in `rawText`.
    public static func make(in rawText: String, matching substring: String) -> NoteParseEvidenceSpan? {
        guard !substring.isEmpty, let range = rawText.range(of: substring) else { return nil }
        let start = range.lowerBound.utf16Offset(in: rawText)
        let end = range.upperBound.utf16Offset(in: rawText)
        let length = end - start
        guard length > 0 else { return nil }
        return NoteParseEvidenceSpan(utf16Location: start, utf16Length: length, quotedText: substring)
    }

    /// Resolves a verified, overflow-safe Swift `Range<String.Index>` inside `rawText`, or `nil`
    /// if the UTF-16 offsets are out of bounds or not aligned to Unicode scalar boundaries.
    public func stringRange(in rawText: String) -> Range<String.Index>? {
        let total = rawText.utf16.count
        guard utf16Location >= 0, utf16Length > 0 else { return nil }
        let (endOffset, overflow) = utf16Location.addingReportingOverflow(utf16Length)
        guard !overflow, endOffset <= total else { return nil }
        let utf16 = rawText.utf16
        let startUTF16 = utf16.index(utf16.startIndex, offsetBy: utf16Location)
        let endUTF16 = utf16.index(utf16.startIndex, offsetBy: endOffset)
        guard let startIndex = String.Index(startUTF16, within: rawText),
              let endIndex = String.Index(endUTF16, within: rawText),
              startIndex < endIndex else {
            return nil
        }
        return startIndex..<endIndex
    }

    /// Validates bounds, UTF-16 scalar alignment and verbatim quote equality against `rawText`.
    public func validatedSubstring(in rawText: String) -> String? {
        guard let range = stringRange(in: rawText) else { return nil }
        let extracted = String(rawText[range])
        guard !extracted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        if !quotedText.isEmpty && quotedText != extracted {
            return nil
        }
        return extracted
    }
}

/// Codable storage wrapper for `LocalResultKind` used inside parse candidates and disambiguation options.
public struct NoteParseTypedKindPayload: Sendable, Equatable, Hashable, Codable {
    public let category: String
    public let amountCents: Int?
    public let cups: Int?
    public let promiseText: String?

    public init(_ kind: LocalResultKind) {
        switch kind {
        case .expenseCandidate(let amountCents):
            self.category = LocalResultCategory.expenseCandidate.rawValue
            self.amountCents = amountCents
            self.cups = nil
            self.promiseText = nil
        case .coffee(let cups):
            self.category = LocalResultCategory.coffee.rawValue
            self.amountCents = nil
            self.cups = cups
            self.promiseText = nil
        case .promise(let text):
            self.category = LocalResultCategory.promise.rawValue
            self.amountCents = nil
            self.cups = nil
            self.promiseText = text
        }
    }

    public var localResultKind: LocalResultKind? {
        LocalResultKind.fromStorageColumns(
            categoryRaw: category,
            valueCents: amountCents.map(Int64.init),
            cups: cups.map(Int64.init),
            promiseText: promiseText
        )
    }
}

/// One explicit choice presented when an ambiguous reference (e.g. "刚才那个") could refer to
/// multiple amounts in the same raw note.
public struct NoteParseDisambiguationOption: Identifiable, Sendable, Equatable, Hashable, Codable {
    public let id: String
    public let label: String
    public let payload: NoteParseTypedKindPayload
    public let evidenceSpan: NoteParseEvidenceSpan

    public init(id: String, label: String, kind: LocalResultKind, evidenceSpan: NoteParseEvidenceSpan) {
        self.id = id
        self.label = label
        self.payload = NoteParseTypedKindPayload(kind)
        self.evidenceSpan = evidenceSpan
    }

    public var kind: LocalResultKind? { payload.localResultKind }
}

/// Bounded raw candidate returned by a `NoteParseChannel` before local deterministic validation.
public struct NoteParseChannelCandidate: Sendable, Equatable, Hashable {
    public let candidateKey: String
    public let category: LocalResultCategory
    public let amountCents: Int?
    public let currencyCode: String?
    public let cups: Int?
    public let promiseText: String?
    public let evidenceSpan: NoteParseEvidenceSpan
    public let disambiguationPrompt: String?
    public let disambiguationOptions: [NoteParseDisambiguationOption]
    public let externalActionAttempt: String?

    public init(
        candidateKey: String,
        category: LocalResultCategory,
        amountCents: Int? = nil,
        currencyCode: String? = nil,
        cups: Int? = nil,
        promiseText: String? = nil,
        evidenceSpan: NoteParseEvidenceSpan,
        disambiguationPrompt: String? = nil,
        disambiguationOptions: [NoteParseDisambiguationOption] = [],
        externalActionAttempt: String? = nil
    ) {
        self.candidateKey = candidateKey
        self.category = category
        self.amountCents = amountCents
        self.currencyCode = currencyCode
        self.cups = cups
        self.promiseText = promiseText
        self.evidenceSpan = evidenceSpan
        self.disambiguationPrompt = disambiguationPrompt
        self.disambiguationOptions = disambiguationOptions
        self.externalActionAttempt = externalActionAttempt
    }
}

/// Bounded single-note parse request. Carries ONLY the selected raw note, never history
/// or other entries or credentials.
public struct NoteParseRequest: Sendable, Equatable, Hashable {
    public let protocolVersion: Int
    public let requestId: String
    public let entryId: UUID
    public let basis: NoteParseBasis
    public let rawText: String

    public var inputVersion: Int { basis.entryVersion }
    public var localResultSnapshot: [LocalResultRevisionSnapshot] { basis.localResultSnapshot }

    public init(
        protocolVersion: Int = NoteParseProtocol.currentVersion,
        requestId: String,
        entryId: UUID,
        basis: NoteParseBasis,
        rawText: String
    ) {
        self.protocolVersion = protocolVersion
        self.requestId = requestId
        self.entryId = entryId
        self.basis = basis
        self.rawText = rawText
    }
}

/// Bounded response returned by a `NoteParseChannel` before local validation.
public struct NoteParseChannelResponse: Sendable, Equatable {
    public let protocolVersion: Int
    public let channelVersion: String
    public let requestId: String
    public let entryId: UUID
    public let basis: NoteParseBasis
    public let candidates: [NoteParseChannelCandidate]
    public let forbiddenExternalActions: [String]

    public var inputVersion: Int { basis.entryVersion }
    public var localResultSnapshot: [LocalResultRevisionSnapshot] { basis.localResultSnapshot }

    public init(
        protocolVersion: Int = NoteParseProtocol.currentVersion,
        channelVersion: String,
        requestId: String,
        entryId: UUID,
        basis: NoteParseBasis,
        candidates: [NoteParseChannelCandidate],
        forbiddenExternalActions: [String] = []
    ) {
        self.protocolVersion = protocolVersion
        self.channelVersion = channelVersion
        self.requestId = requestId
        self.entryId = entryId
        self.basis = basis
        self.candidates = candidates
        self.forbiddenExternalActions = forbiddenExternalActions
    }
}

public enum NoteParseChannelError: Error, Sendable, Equatable {
    case unavailable
    case timedOut
    case malformedOutput(String)
    case unauthorizedExternalAction(String)
    case cancelled
}

/// Explicit model channel boundary. Production ships only `UnavailableNoteParseChannel` (zero
/// outbound network calls) until an authorized endpoint and owner config are approved.
public protocol NoteParseChannel: Sendable {
    var channelVersion: String { get }
    var isAvailable: Bool { get }
    func parse(_ request: NoteParseRequest) async throws -> NoteParseChannelResponse
}

/// Default production channel: makes ZERO outbound network calls and cleanly reports unavailable so
/// the user can continue recording manually.
public struct UnavailableNoteParseChannel: NoteParseChannel {
    public let channelVersion: String = "unavailable-v1"
    public let isAvailable: Bool = false

    public init() {}

    public func parse(_ request: NoteParseRequest) async throws -> NoteParseChannelResponse {
        throw NoteParseChannelError.unavailable
    }
}

public enum NoteParseCandidateStatus: String, Sendable, Equatable, Hashable, Codable {
    case pending
    case rejected
    case confirmed

    public var displayTitle: String {
        switch self {
        case .pending:
            return "待确认建议"
        case .rejected:
            return "已拒绝"
        case .confirmed:
            return "已确认"
        }
    }
}

/// One locally validated suggestion derived from a single raw note parse request.
public struct NoteParseCandidate: Identifiable, Sendable, Equatable, Hashable {
    public let id: UUID
    public let requestId: String
    public let entryId: UUID
    public let candidateKey: String
    public let sourceVersionNumber: Int
    public let kind: LocalResultKind
    public let evidenceSpan: NoteParseEvidenceSpan
    public let disambiguationPrompt: String?
    public let disambiguationOptions: [NoteParseDisambiguationOption]
    public let selectedDisambiguationOptionId: String?
    public let status: NoteParseCandidateStatus
    public let linkedLocalResultId: UUID?

    public init(
        id: UUID = UUID(),
        requestId: String,
        entryId: UUID,
        candidateKey: String,
        sourceVersionNumber: Int,
        kind: LocalResultKind,
        evidenceSpan: NoteParseEvidenceSpan,
        disambiguationPrompt: String? = nil,
        disambiguationOptions: [NoteParseDisambiguationOption] = [],
        selectedDisambiguationOptionId: String? = nil,
        status: NoteParseCandidateStatus = .pending,
        linkedLocalResultId: UUID? = nil
    ) {
        self.id = id
        self.requestId = requestId
        self.entryId = entryId
        self.candidateKey = candidateKey
        self.sourceVersionNumber = sourceVersionNumber
        self.kind = kind
        self.evidenceSpan = evidenceSpan
        self.disambiguationPrompt = disambiguationPrompt
        self.disambiguationOptions = disambiguationOptions
        self.selectedDisambiguationOptionId = selectedDisambiguationOptionId
        self.status = status
        self.linkedLocalResultId = linkedLocalResultId
    }

    public var category: LocalResultCategory { kind.category }

    public var requiresDisambiguationSelection: Bool {
        !disambiguationOptions.isEmpty && selectedDisambiguationOptionId == nil
    }
}

public enum NoteParseStatus: String, Sendable, Equatable, Hashable, Codable {
    case idle
    case processing
    case readyForReview = "ready_for_review"
    case noActionableCandidates = "no_actionable_candidates"
    case confirmed
    case refused
    case unavailable
    case timedOut = "timed_out"
    case malformed
    case staleRejected = "stale_rejected"
    case securityBlocked = "security_blocked"

    public var userMessage: String {
        switch self {
        case .idle:
            return ""
        case .processing:
            return "正在分析这条原文…（仅发送当前这一条）"
        case .readyForReview:
            return "分析完成，请核对证据片段后选择确认或拒绝"
        case .noActionableCandidates:
            return "未发现可确认的已发生个人记录，原文保持不变"
        case .confirmed:
            return "已确认所选建议到本地结果"
        case .refused:
            return "已拒绝外发，未发送任何请求，可继续手动记录"
        case .unavailable:
            return "当前没有可用的分析通道，原文已安全保存，可继续手动记录"
        case .timedOut:
            return "分析超过 15 秒未返回，原文已安全保存，可继续手动记录"
        case .malformed:
            return "分析返回格式无效，已忽略，原有结果未受影响"
        case .staleRejected:
            return "分析结果已过期，未覆盖你的手动修改"
        case .securityBlocked:
            return "检测到越权外发指令，已拦截，未执行任何外部操作"
        }
    }
}

/// Local parse receipt stored on device. Carries only protocol/channel version, request identity,
/// entry/snapshot basis, status, counts and sanitized summary — never credentials, tokens or secrets.
public struct NoteParseReceipt: Identifiable, Sendable, Equatable, Hashable {
    public let id: UUID
    public let requestId: String
    public let entryId: UUID
    public let basis: NoteParseBasis
    public let protocolVersion: Int
    public let channelVersion: String
    public let status: NoteParseStatus
    public let candidateCount: Int
    public let excludedCount: Int
    public let sanitizedSummary: String
    public let createdAt: Date
    public let updatedAt: Date

    public var inputVersion: Int { basis.entryVersion }
    public var localResultSnapshot: [LocalResultRevisionSnapshot] { basis.localResultSnapshot }

    public init(
        id: UUID = UUID(),
        requestId: String,
        entryId: UUID,
        basis: NoteParseBasis,
        protocolVersion: Int = NoteParseProtocol.currentVersion,
        channelVersion: String,
        status: NoteParseStatus,
        candidateCount: Int,
        excludedCount: Int,
        sanitizedSummary: String,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.requestId = requestId
        self.entryId = entryId
        self.basis = basis
        self.protocolVersion = protocolVersion
        self.channelVersion = channelVersion
        self.status = status
        self.candidateCount = candidateCount
        self.excludedCount = excludedCount
        self.sanitizedSummary = sanitizedSummary
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct NoteParseSaveResult: Sendable, Equatable {
    public let receipt: NoteParseReceipt
    public let candidates: [NoteParseCandidate]
    public let wasDeduplicated: Bool

    public init(receipt: NoteParseReceipt, candidates: [NoteParseCandidate], wasDeduplicated: Bool) {
        self.receipt = receipt
        self.candidates = candidates
        self.wasDeduplicated = wasDeduplicated
    }
}

public struct NoteParseConfirmResult: Sendable, Equatable {
    public let confirmationReceipt: LocalConfirmationReceipt
    public let parseReceipt: NoteParseReceipt
    public let candidates: [NoteParseCandidate]

    public init(
        confirmationReceipt: LocalConfirmationReceipt,
        parseReceipt: NoteParseReceipt,
        candidates: [NoteParseCandidate]
    ) {
        self.confirmationReceipt = confirmationReceipt
        self.parseReceipt = parseReceipt
        self.candidates = candidates
    }
}

public protocol NoteParseStore: Sendable {
    func saveParseOutcome(
        receipt: NoteParseReceipt,
        candidates: [NoteParseCandidate],
        expectedBasis: NoteParseBasis?
    ) throws -> NoteParseSaveResult

    func updateParseCandidateValue(id: UUID, kind: LocalResultKind) throws -> NoteParseCandidate
    func selectParseDisambiguation(candidateId: UUID, optionId: String) throws -> NoteParseCandidate
    func rejectParseCandidate(id: UUID) throws -> NoteParseCandidate

    func confirmParseCandidates(
        entryId: UUID,
        requestId: String,
        expectedBasis: NoteParseBasis
    ) throws -> NoteParseConfirmResult

    func fetchParseReceipts(entryId: UUID) throws -> [NoteParseReceipt]
    func fetchParseCandidates(entryId: UUID, requestId: String) throws -> [NoteParseCandidate]
    func fetchLatestParseState(entryId: UUID) throws -> (receipt: NoteParseReceipt, candidates: [NoteParseCandidate])?
}

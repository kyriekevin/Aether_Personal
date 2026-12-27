import Foundation

/// Normalized bounding box in top-left `[0...1]` image coordinates so SwiftUI overlays map
/// directly via `(x * width, y * height, width * width, height * height)`.
public struct NormalizedBoundingBox: Sendable, Equatable, Hashable, Codable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = max(0, min(1, x))
        self.y = max(0, min(1, y))
        self.width = max(0, min(1 - self.x, width))
        self.height = max(0, min(1 - self.y, height))
    }

    /// Converts Vision's bottom-left normalized bounding box into top-left `[0...1]` space.
    public static func fromVisionBottomLeft(x: Double, y: Double, width: Double, height: Double) -> NormalizedBoundingBox {
        NormalizedBoundingBox(x: x, y: 1.0 - y - height, width: width, height: height)
    }

    public var midY: Double { y + height / 2.0 }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }

    public func union(_ other: NormalizedBoundingBox) -> NormalizedBoundingBox {
        let minX = min(self.x, other.x)
        let minY = min(self.y, other.y)
        let maxX = max(self.maxX, other.maxX)
        let maxY = max(self.maxY, other.maxY)
        return NormalizedBoundingBox(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

/// One on-device OCR text observation with its top-left normalized bounding box and confidence.
public struct ScreenshotTextObservation: Identifiable, Sendable, Equatable, Hashable, Codable {
    public let id: String
    public let text: String
    public let boundingBox: NormalizedBoundingBox
    public let confidence: Double

    public init(
        id: String,
        text: String,
        boundingBox: NormalizedBoundingBox,
        confidence: Double
    ) {
        self.id = id
        self.text = text
        self.boundingBox = boundingBox
        self.confidence = confidence
    }
}

public enum ScreenshotAmountRole: String, Sendable, Equatable, Hashable, Codable {
    case actualPaid = "actual_paid"
    case originalPrice = "original_price"
    case discount = "discount"
    case total = "total"
    case genericAmount = "generic_amount"

    public var defaultLabel: String {
        switch self {
        case .actualPaid:
            return "实付"
        case .originalPrice:
            return "原价"
        case .discount:
            return "优惠"
        case .total:
            return "合计"
        case .genericAmount:
            return "金额"
        }
    }
}

/// One extracted CNY amount candidate linked to its OCR observation and evidence box.
public struct ScreenshotAmountCandidate: Identifiable, Sendable, Equatable, Hashable, Codable {
    public let id: String
    public let amountCents: Int
    public let label: String
    public let role: ScreenshotAmountRole
    public let isRecommendedActual: Bool
    public let observationId: String
    public let boundingBox: NormalizedBoundingBox
    public let confidence: Double
    public let matchedText: String

    public init(
        id: String,
        amountCents: Int,
        label: String,
        role: ScreenshotAmountRole,
        isRecommendedActual: Bool,
        observationId: String,
        boundingBox: NormalizedBoundingBox,
        confidence: Double,
        matchedText: String
    ) {
        self.id = id
        self.amountCents = amountCents
        self.label = label
        self.role = role
        self.isRecommendedActual = isRecommendedActual
        self.observationId = observationId
        self.boundingBox = boundingBox
        self.confidence = confidence
        self.matchedText = matchedText
    }

    public var formattedAmount: String {
        LocalResultKind.formatCNY(cents: amountCents)
    }

    public var displayTitle: String {
        isRecommendedActual ? "\(label)（推荐）" : label
    }
}

public enum ScreenshotRecognitionStatus: String, Sendable, Equatable, Codable {
    case recognized
    case uncertain
}

/// Full output of local on-device screenshot OCR and receipt amount parsing.
public struct ScreenshotRecognitionResult: Sendable, Equatable {
    public let contentSha256: String
    public let status: ScreenshotRecognitionStatus
    public let sharpnessScore: Double?
    public let observations: [ScreenshotTextObservation]
    public let candidates: [ScreenshotAmountCandidate]
    public let recommendedCandidate: ScreenshotAmountCandidate?
    public let ignoredInstructionSnippets: [String]
    public let uncertainReason: String?

    public init(
        contentSha256: String,
        status: ScreenshotRecognitionStatus,
        sharpnessScore: Double?,
        observations: [ScreenshotTextObservation],
        candidates: [ScreenshotAmountCandidate],
        recommendedCandidate: ScreenshotAmountCandidate?,
        ignoredInstructionSnippets: [String],
        uncertainReason: String?
    ) {
        self.contentSha256 = contentSha256
        self.status = status
        self.sharpnessScore = sharpnessScore
        self.observations = observations
        self.candidates = candidates
        self.recommendedCandidate = recommendedCandidate
        self.ignoredInstructionSnippets = ignoredInstructionSnippets
        self.uncertainReason = uncertainReason
    }
}

/// Persisted local screenshot extraction linked 1:1 with a local timeline entry and PA-05 expense
/// candidate. Never represents a formal accounting entry and never sends data off-device.
public struct ScreenshotExtractionRecord: Identifiable, Sendable, Equatable, Hashable {
    public let id: UUID
    public let contentSha256: String
    public let entryId: UUID
    public let localResultId: UUID
    public let protectedImagePath: String
    public let amountCents: Int
    public let selectedLabel: String
    public let localResultState: LocalResultState
    public let observations: [ScreenshotTextObservation]
    public let candidates: [ScreenshotAmountCandidate]
    public let ignoredInstructions: [String]
    public let createdAt: Date
    public let updatedAt: Date

    public init(
        id: UUID,
        contentSha256: String,
        entryId: UUID,
        localResultId: UUID,
        protectedImagePath: String,
        amountCents: Int,
        selectedLabel: String,
        localResultState: LocalResultState = .confirmed,
        observations: [ScreenshotTextObservation],
        candidates: [ScreenshotAmountCandidate],
        ignoredInstructions: [String],
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.contentSha256 = contentSha256
        self.entryId = entryId
        self.localResultId = localResultId
        self.protectedImagePath = protectedImagePath
        self.amountCents = amountCents
        self.selectedLabel = selectedLabel
        self.localResultState = localResultState
        self.observations = observations
        self.candidates = candidates
        self.ignoredInstructions = ignoredInstructions
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var formattedAmount: String {
        LocalResultKind.formatCNY(cents: amountCents)
    }

    /// Matches the actually confirmed OCR candidate for highlight overlays after save or duplicate
    /// reopen: prefers an exact `(label, amountCents)` match, then falls back to `selectedLabel`
    /// when the confirmed amount was later edited.
    public var matchedSelectedCandidateId: String? {
        if let exact = candidates.first(where: { $0.label == selectedLabel && $0.amountCents == amountCents }) {
            return exact.id
        }
        if let byLabel = candidates.first(where: { $0.label == selectedLabel }) {
            return byLabel.id
        }
        return nil
    }
}

/// Input payload for persisting a local screenshot extraction and its linked PA-05 expense candidate.
public struct ScreenshotExtractionDraft: Sendable, Equatable {
    public let contentSha256: String
    public let imageData: Data
    public let amountCents: Int
    public let selectedLabel: String
    public let observations: [ScreenshotTextObservation]
    public let candidates: [ScreenshotAmountCandidate]
    public let ignoredInstructions: [String]

    public init(
        contentSha256: String,
        imageData: Data,
        amountCents: Int,
        selectedLabel: String,
        observations: [ScreenshotTextObservation] = [],
        candidates: [ScreenshotAmountCandidate] = [],
        ignoredInstructions: [String] = []
    ) {
        self.contentSha256 = contentSha256
        self.imageData = imageData
        self.amountCents = amountCents
        self.selectedLabel = selectedLabel
        self.observations = observations
        self.candidates = candidates
        self.ignoredInstructions = ignoredInstructions
    }
}

public struct ScreenshotExtractionCommitReceipt: Sendable, Equatable {
    public let extraction: ScreenshotExtractionRecord
    public let entry: TimelineEntry
    public let localResult: LocalResult
    public let wasDuplicate: Bool

    public init(
        extraction: ScreenshotExtractionRecord,
        entry: TimelineEntry,
        localResult: LocalResult,
        wasDuplicate: Bool
    ) {
        self.extraction = extraction
        self.entry = entry
        self.localResult = localResult
        self.wasDuplicate = wasDuplicate
    }
}

public protocol ScreenshotRecognizer: Sendable {
    func recognize(imageData: Data) async throws -> ScreenshotRecognitionResult
}

public protocol ScreenshotStore: TimelineStore {
    func fetchScreenshotExtraction(contentSha256: String) throws -> ScreenshotExtractionRecord?
    func fetchScreenshotExtraction(id: UUID) throws -> ScreenshotExtractionRecord?
    func fetchAllScreenshotExtractions() throws -> [ScreenshotExtractionRecord]
    func saveScreenshotExtraction(_ draft: ScreenshotExtractionDraft) throws -> ScreenshotExtractionCommitReceipt
    func updateScreenshotExtractionAmount(
        extractionId: UUID,
        amountCents: Int
    ) throws -> ScreenshotExtractionCommitReceipt
    func loadProtectedScreenshotData(relativePath: String) throws -> Data?
    func protectedScreenshotURL(relativePath: String) -> URL
}

import Foundation

public struct PhotoRecommendationSelection: Equatable, Sendable {
    public let photoLocalIdentifier: String
    public let reason: String

    public init(photoLocalIdentifier: String, reason: String) {
        self.photoLocalIdentifier = photoLocalIdentifier
        self.reason = reason
    }
}

/// Deterministic representative-photo selection from local cues only:
/// 1. favorite (explicit user signal)
/// 2. time proximity to a timed journal entry on the same local day (absent if the day has no timed entry)
/// 3. sharpness estimated locally from a small preview (absent if the preview cannot be decoded)
/// 4. pixel resolution when known (never guessed when dimensions are missing)
/// 5. local identifier ascending as a stable tie-break
/// Sharpness is only evaluated for a metadata shortlist of `shortlistLimit` photos, keeping selection
/// bounded while remaining deterministic.
public enum PhotoRecommendationEngine {
    static let shortlistLimit = 16
    static let previewPixelSize = 128

    private struct Candidate {
        let asset: PhotoAssetCandidate
        let timeDistance: TimeInterval?
        let pixelCount: Int?
        var sharpness: Double?
    }

    /// Assets whose creation date falls on `day` in the local time zone. Assets without a creation
    /// date are never assigned to a guessed day.
    public static func assets(
        on day: EventCalendarDay,
        in assets: [PhotoAssetCandidate],
        timeZone: TimeZone
    ) -> [PhotoAssetCandidate] {
        assets.filter { asset in
            guard let creationDate = asset.creationDate else { return false }
            return EventCalendarDay(date: creationDate, timeZone: timeZone) == day
        }
    }

    public static func selectRepresentative(
        for day: EventCalendarDay,
        assets: [PhotoAssetCandidate],
        entries: [TimelineEntry],
        timeZone: TimeZone,
        thumbnailLoader: @escaping @Sendable (String, Int) async -> Data?
    ) async -> PhotoRecommendationSelection? {
        let dayAssets = Self.assets(on: day, in: assets, timeZone: timeZone)
        guard !dayAssets.isEmpty else { return nil }
        let timedInstants: [Date] = entries.compactMap { entry in
            guard entry.eventDay == day, let instant = entry.occurredAt else { return nil }
            return instant
        }
        var candidates: [Candidate] = dayAssets.map { asset in
            let distance: TimeInterval?
            if !timedInstants.isEmpty, let creationDate = asset.creationDate {
                distance = timedInstants.map { abs(creationDate.timeIntervalSince($0)) }.min()
            } else {
                distance = nil
            }
            return Candidate(
                asset: asset,
                timeDistance: distance,
                pixelCount: asset.pixelCount,
                sharpness: nil
            )
        }
        candidates.sort(by: metadataBefore)
        var shortlist = Array(candidates.prefix(shortlistLimit))

        let scores: [String: Double] = await withTaskGroup(
            of: (String, Double?).self,
            returning: [String: Double].self
        ) { group in
            for candidate in shortlist {
                let identifier = candidate.asset.localIdentifier
                group.addTask {
                    guard let data = await thumbnailLoader(identifier, previewPixelSize) else {
                        return (identifier, nil)
                    }
                    return (identifier, PhotoSharpness.score(ofImageData: data))
                }
            }
            var result: [String: Double] = [:]
            for await (identifier, score) in group {
                if let score {
                    result[identifier] = score
                }
            }
            return result
        }
        for index in shortlist.indices {
            shortlist[index].sharpness = scores[shortlist[index].asset.localIdentifier]
        }

        let ordered = shortlist.sorted(by: finalBefore)
        guard let winner = ordered.first else { return nil }
        let reason = reasonText(for: winner, runnerUp: ordered.dropFirst().first)
        return PhotoRecommendationSelection(
            photoLocalIdentifier: winner.asset.localIdentifier,
            reason: reason
        )
    }

    private static func metadataBefore(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
        if lhs.asset.isFavorite != rhs.asset.isFavorite {
            return lhs.asset.isFavorite
        }
        if let lhsTime = lhs.timeDistance, let rhsTime = rhs.timeDistance, lhsTime != rhsTime {
            return lhsTime < rhsTime
        }
        if let lhsPixels = lhs.pixelCount, let rhsPixels = rhs.pixelCount, lhsPixels != rhsPixels {
            return lhsPixels > rhsPixels
        }
        if (lhs.pixelCount != nil) != (rhs.pixelCount != nil) {
            return lhs.pixelCount != nil
        }
        return lhs.asset.localIdentifier < rhs.asset.localIdentifier
    }

    private static func finalBefore(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
        if lhs.asset.isFavorite != rhs.asset.isFavorite {
            return lhs.asset.isFavorite
        }
        if let lhsTime = lhs.timeDistance, let rhsTime = rhs.timeDistance, lhsTime != rhsTime {
            return lhsTime < rhsTime
        }
        switch (lhs.sharpness, rhs.sharpness) {
        case let (lhsScore?, rhsScore?):
            if lhsScore != rhsScore {
                return lhsScore > rhsScore
            }
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        default:
            break
        }
        if let lhsPixels = lhs.pixelCount, let rhsPixels = rhs.pixelCount, lhsPixels != rhsPixels {
            return lhsPixels > rhsPixels
        }
        if (lhs.pixelCount != nil) != (rhs.pixelCount != nil) {
            return lhs.pixelCount != nil
        }
        return lhs.asset.localIdentifier < rhs.asset.localIdentifier
    }

    private static func reasonText(for winner: Candidate, runnerUp: Candidate?) -> String {
        guard let runnerUp else {
            return winner.asset.isFavorite
                ? PhotoRecommendationReason.favorite
                : PhotoRecommendationReason.singlePhoto
        }
        var parts: [String] = []
        if winner.asset.isFavorite {
            if !runnerUp.asset.isFavorite {
                return PhotoRecommendationReason.favorite
            }
            parts.append(PhotoRecommendationReason.favorite)
        }
        if let lhsTime = winner.timeDistance,
           let rhsTime = runnerUp.timeDistance,
           lhsTime != rhsTime {
            parts.append(PhotoRecommendationReason.timeNearest)
            return parts.joined(separator: "，")
        }
        switch (winner.sharpness, runnerUp.sharpness) {
        case let (lhsScore?, rhsScore?):
            if lhsScore != rhsScore {
                parts.append(PhotoRecommendationReason.sharpest)
                return parts.joined(separator: "，")
            }
        case (_?, nil):
            parts.append(PhotoRecommendationReason.sharpest)
            return parts.joined(separator: "，")
        default:
            break
        }
        if let lhsPixels = winner.pixelCount,
           let rhsPixels = runnerUp.pixelCount,
           lhsPixels != rhsPixels {
            parts.append(PhotoRecommendationReason.highestResolution)
            return parts.joined(separator: "，")
        }
        if winner.pixelCount != nil && runnerUp.pixelCount == nil {
            parts.append(PhotoRecommendationReason.resolutionKnown)
            return parts.joined(separator: "，")
        }
        parts.append(PhotoRecommendationReason.stableOrder)
        return parts.joined(separator: "，")
    }
}

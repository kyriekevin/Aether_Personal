import Foundation

public struct PhotoRecommendationSelection: Equatable, Sendable {
    public let photoLocalIdentifier: String
    public let reason: PhotoRecommendationReasonCode

    public init(photoLocalIdentifier: String, reason: PhotoRecommendationReasonCode) {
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

    /// One ordered definition of the selection criteria, shared by the metadata sort (sharpness is
    /// still nil there, so that criterion ties), the final sort, and reason generation.
    private enum SelectionCriterion: CaseIterable {
        case favorite
        case timeProximity
        case sharpness
        case resolution
        case stableIdentifier

        /// `true` when `lhs` sorts before `rhs`, `false` when after, `nil` when this criterion
        /// treats them as tied and the next criterion decides.
        func precedes(_ lhs: Candidate, _ rhs: Candidate) -> Bool? {
            switch self {
            case .favorite:
                guard lhs.asset.isFavorite != rhs.asset.isFavorite else { return nil }
                return lhs.asset.isFavorite
            case .timeProximity:
                guard let lhsTime = lhs.timeDistance,
                      let rhsTime = rhs.timeDistance,
                      lhsTime != rhsTime else {
                    return nil
                }
                return lhsTime < rhsTime
            case .sharpness:
                switch (lhs.sharpness, rhs.sharpness) {
                case let (lhsScore?, rhsScore?) where lhsScore != rhsScore:
                    return lhsScore > rhsScore
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                default:
                    return nil
                }
            case .resolution:
                if let lhsPixels = lhs.pixelCount, let rhsPixels = rhs.pixelCount, lhsPixels != rhsPixels {
                    return lhsPixels > rhsPixels
                }
                if (lhs.pixelCount != nil) != (rhs.pixelCount != nil) {
                    return lhs.pixelCount != nil
                }
                return nil
            case .stableIdentifier:
                guard lhs.asset.localIdentifier != rhs.asset.localIdentifier else { return nil }
                return lhs.asset.localIdentifier < rhs.asset.localIdentifier
            }
        }
    }

    private static let orderedCriteria = SelectionCriterion.allCases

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
        candidates.sort(by: orderedBefore)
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

        let ordered = shortlist.sorted(by: orderedBefore)
        guard let winner = ordered.first else { return nil }
        let reason = reasonCode(for: winner, runnerUp: ordered.dropFirst().first)
        return PhotoRecommendationSelection(
            photoLocalIdentifier: winner.asset.localIdentifier,
            reason: reason
        )
    }

    private static func orderedBefore(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
        for criterion in orderedCriteria {
            if let result = criterion.precedes(lhs, rhs) {
                return result
            }
        }
        return false
    }

    private static func reasonCode(
        for winner: Candidate,
        runnerUp: Candidate?
    ) -> PhotoRecommendationReasonCode {
        guard let runnerUp else {
            return winner.asset.isFavorite ? .favorite : .singlePhoto
        }
        let favoritePrefix = winner.asset.isFavorite
        if favoritePrefix && !runnerUp.asset.isFavorite {
            return .favorite
        }
        for criterion in orderedCriteria {
            guard criterion.precedes(winner, runnerUp) == true else { continue }
            switch criterion {
            case .favorite:
                // A favorite winner over a non-favorite runner-up returned above.
                continue
            case .timeProximity:
                return favoritePrefix ? .favoriteTimeNearest : .timeNearest
            case .sharpness:
                return favoritePrefix ? .favoriteSharpest : .sharpest
            case .resolution:
                let bothKnown = winner.pixelCount != nil && runnerUp.pixelCount != nil
                if favoritePrefix {
                    return bothKnown ? .favoriteHighestResolution : .favoriteResolutionKnown
                }
                return bothKnown ? .highestResolution : .resolutionKnown
            case .stableIdentifier:
                return favoritePrefix ? .favoriteStableOrder : .stableOrder
            }
        }
        return favoritePrefix ? .favorite : .stableOrder
    }
}

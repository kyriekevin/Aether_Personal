import Foundation

/// Photo-library authorization state presented to the review page.
public enum PhotoAuthorizationState: String, Sendable, Equatable {
    case notDetermined
    case denied
    case restricted
    case authorized
    case limited

    /// Limited access still lets the app read the photos the user explicitly selected.
    public var isAuthorized: Bool {
        self == .authorized || self == .limited
    }

    public var displayTitle: String {
        switch self {
        case .notDetermined:
            return "尚未授权相册"
        case .denied:
            return "未授权读取相册"
        case .restricted:
            return "相册读取受限"
        case .authorized:
            return "已授权读取本机相册"
        case .limited:
            return "已授权读取所选照片"
        }
    }

    public var detailText: String {
        switch self {
        case .notDetermined:
            return "需要你单独允许后，才会读取本机相册来推荐每日代表照片；不授权也能用文字卡回顾。"
        case .denied:
            return "没有相册权限，回顾只显示文字卡，不读取任何照片，也不会上传。"
        case .restricted:
            return "此设备限制了相册读取，回顾只显示文字卡。"
        case .authorized:
            return "只在本机读取和处理照片，不上传照片或其他信息。"
        case .limited:
            return "只读取你选择允许的照片，只在本机处理，不上传。"
        }
    }

    public var iconName: String {
        switch self {
        case .authorized, .limited:
            return "photo.on.rectangle.angled"
        case .notDetermined:
            return "photo.on.rectangle"
        case .denied, .restricted:
            return "photo.badge.exclamationmark"
        }
    }
}

/// Metadata for one local photo asset; missing creation date or dimensions stay nil/zero and are never guessed.
public struct PhotoAssetCandidate: Sendable, Equatable, Hashable {
    public let localIdentifier: String
    public let creationDate: Date?
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let isFavorite: Bool

    public init(
        localIdentifier: String,
        creationDate: Date?,
        pixelWidth: Int,
        pixelHeight: Int,
        isFavorite: Bool = false
    ) {
        self.localIdentifier = localIdentifier
        self.creationDate = creationDate
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.isFavorite = isFavorite
    }

    public var pixelCount: Int? {
        guard pixelWidth > 0, pixelHeight > 0 else { return nil }
        return pixelWidth * pixelHeight
    }
}

/// Narrow boundary to the on-device photo library. Implementations only read; there is no write API.
public protocol PhotoLibraryProviding: Sendable {
    func authorizationState() -> PhotoAuthorizationState
    func requestAuthorization() async -> PhotoAuthorizationState
    func fetchPhotoCandidates() async throws -> [PhotoAssetCandidate]
    func loadThumbnailData(forLocalIdentifier localIdentifier: String, targetPixelSize: Int) async throws -> Data?
}

public enum PhotoRecommendationSource: String, Sendable, Equatable {
    case automatic
    case userReplaced = "user_replaced"

    public var displayTitle: String {
        switch self {
        case .automatic:
            return "自动推荐"
        case .userReplaced:
            return "已替换"
        }
    }
}

/// Stable codes persisted for why a photo was picked. User-facing wording lives in `displayText`
/// so the archive never stores a presentation string.
public enum PhotoRecommendationReasonCode: String, Sendable, Equatable, CaseIterable {
    case favorite = "favorite"
    case favoriteTimeNearest = "favorite_time_nearest"
    case favoriteSharpest = "favorite_sharpest"
    case favoriteHighestResolution = "favorite_highest_resolution"
    case favoriteResolutionKnown = "favorite_resolution_known"
    case favoriteStableOrder = "favorite_stable_order"
    case timeNearest = "time_nearest"
    case sharpest = "sharpest"
    case highestResolution = "highest_resolution"
    case resolutionKnown = "resolution_known"
    case stableOrder = "stable_order"
    case singlePhoto = "single_photo"
    case userReplaced = "user_replaced"

    public var displayText: String {
        switch self {
        case .favorite:
            return "你收藏的照片"
        case .favoriteTimeNearest:
            return "你收藏的照片，离当天记录最近"
        case .favoriteSharpest:
            return "你收藏的照片，当天画面最清晰"
        case .favoriteHighestResolution:
            return "你收藏的照片，当天画面尺寸最大"
        case .favoriteResolutionKnown:
            return "你收藏的照片，当天画面尺寸可确认"
        case .favoriteStableOrder:
            return "你收藏的照片，当天照片中按稳定顺序选取"
        case .timeNearest:
            return "离当天记录最近"
        case .sharpest:
            return "当天画面最清晰"
        case .highestResolution:
            return "当天画面尺寸最大"
        case .resolutionKnown:
            return "当天画面尺寸可确认"
        case .stableOrder:
            return "当天照片中按稳定顺序选取"
        case .singlePhoto:
            return "当天唯一的照片"
        case .userReplaced:
            return "你手动选择的照片"
        }
    }
}

/// The only persisted recommendation data: local day, local photo identifier, reason code and
/// whether the user replaced it. No thumbnails, timestamps or other photo metadata are stored.
public struct PhotoRecommendation: Sendable, Equatable, Hashable {
    public let day: EventCalendarDay
    public let photoLocalIdentifier: String
    public let reason: PhotoRecommendationReasonCode
    public let source: PhotoRecommendationSource

    public init(
        day: EventCalendarDay,
        photoLocalIdentifier: String,
        reason: PhotoRecommendationReasonCode,
        source: PhotoRecommendationSource
    ) {
        self.day = day
        self.photoLocalIdentifier = photoLocalIdentifier
        self.reason = reason
        self.source = source
    }
}

public protocol PhotoRecommendationStore: Sendable {
    func fetchPhotoRecommendations() throws -> [PhotoRecommendation]
    func savePhotoRecommendation(_ recommendation: PhotoRecommendation) throws
    func savePhotoRecommendation(_ recommendation: PhotoRecommendation, expectedPrivacyWipeEpoch: Int64?) throws
    func fetchHiddenPhotoDays() throws -> Set<EventCalendarDay>
    func hidePhotoDay(_ day: EventCalendarDay) throws
    /// Clears every cached photo identifier and reason. Hidden-day flags carry no photo data and remain.
    func clearPhotoRecommendationCache() throws
}

public extension PhotoRecommendationStore {
    func savePhotoRecommendation(
        _ recommendation: PhotoRecommendation,
        expectedPrivacyWipeEpoch: Int64?
    ) throws {
        try savePhotoRecommendation(recommendation)
    }
}

/// Combined local archive seam used by the review page.
public protocol PhotoReviewStore: TimelineStore, PhotoRecommendationStore {}

public struct ReviewPhotoTextCardPresentation: Equatable, Sendable {
    public let title: String
    public let detail: String
    public let iconName: String

    public init(title: String, detail: String, iconName: String) {
        self.title = title
        self.detail = detail
        self.iconName = iconName
    }
}

public enum ReviewPhotoTextCardReason: Equatable, Sendable {
    case unauthorized(PhotoAuthorizationState)
    case hidden
    case noPhotos

    public var presentation: ReviewPhotoTextCardPresentation {
        switch self {
        case .unauthorized:
            return ReviewPhotoTextCardPresentation(
                title: "未开启相册读取，仅显示文字卡",
                detail: "授权后才会读取本机相册；现在仍可查看当天文字。",
                iconName: "text.alignleft"
            )
        case .hidden:
            return ReviewPhotoTextCardPresentation(
                title: "已隐藏这一天的照片推荐",
                detail: "原相册照片未删除，也不会修改。",
                iconName: "eye.slash"
            )
        case .noPhotos:
            return ReviewPhotoTextCardPresentation(
                title: "这一天没有可推荐的照片",
                detail: "不猜测缺失的照片信息；仍可查看当天文字记录。",
                iconName: "photo.on.rectangle"
            )
        }
    }

    /// Stable identity for SwiftUI `.task(id:)` when the card state changes.
    public var stateKey: String {
        switch self {
        case .unauthorized(let state):
            return "text-unauthorized-\(state.rawValue)"
        case .hidden:
            return "text-hidden"
        case .noPhotos:
            return "text-nophotos"
        }
    }
}

public enum ReviewDayPhotoState: Equatable, Sendable {
    case loading
    case recommended(PhotoRecommendation, thumbnailData: Data?)
    case textOnly(ReviewPhotoTextCardReason)

    /// Stable identity that re-runs the card task only when the day's presentation state changes.
    public var stateKey: String {
        switch self {
        case .loading:
            return "loading"
        case .recommended(let recommendation, let data):
            return data == nil
                ? "recommended-nil-\(recommendation.photoLocalIdentifier)"
                : "recommended-\(recommendation.photoLocalIdentifier)"
        case .textOnly(let reason):
            return reason.stateKey
        }
    }

    /// Text-only cards never need a generation task: unauthorized cards have no photo access,
    /// hidden days stay hidden, and days without photos have nothing to pick.
    public var needsGenerationTask: Bool {
        switch self {
        case .loading:
            return true
        case .recommended(_, let data):
            return data == nil
        case .textOnly:
            return false
        }
    }
}

public struct ReviewDayTextEntry: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timeText: String
    public let rawText: String

    public init(id: UUID, timeText: String, rawText: String) {
        self.id = id
        self.timeText = timeText
        self.rawText = rawText
    }
}

public struct PhotoReviewDayCard: Identifiable, Equatable, Sendable {
    public var id: String { day.isoString }
    public let day: EventCalendarDay
    public let entries: [ReviewDayTextEntry]
    public let photoState: ReviewDayPhotoState

    public init(day: EventCalendarDay, entries: [ReviewDayTextEntry], photoState: ReviewDayPhotoState) {
        self.day = day
        self.entries = entries
        self.photoState = photoState
    }
}

public struct ReviewReplacementCandidate: Identifiable, Equatable, Sendable {
    public var id: String { localIdentifier }
    public let localIdentifier: String
    public let timeText: String?
    public let dimensionText: String?
    public let thumbnailData: Data?

    public init(
        localIdentifier: String,
        timeText: String?,
        dimensionText: String?,
        thumbnailData: Data?
    ) {
        self.localIdentifier = localIdentifier
        self.timeText = timeText
        self.dimensionText = dimensionText
        self.thumbnailData = thumbnailData
    }
}

/// Photo layer state shown for one selected day inside Timeline's Calendar view (PA-30).
/// Unauthorized, revoked, hidden, or photo-free days must always resolve to `.none`.
public enum PhotoCalendarDayState: Equatable, Sendable {
    case none
    case loading(photoCount: Int)
    case recommended(PhotoRecommendation, thumbnailData: Data?, photoCount: Int)

    public var isVisible: Bool {
        switch self {
        case .none:
            return false
        case .loading, .recommended:
            return true
        }
    }

    public var photoCount: Int {
        switch self {
        case .none:
            return 0
        case .loading(let count):
            return count
        case .recommended(_, _, let count):
            return count
        }
    }

    public var thumbnailData: Data? {
        switch self {
        case .recommended(_, let data, _):
            return data
        case .none, .loading:
            return nil
        }
    }

    public var stateKey: String {
        switch self {
        case .none:
            return "calendar-photo-none"
        case .loading(let count):
            return "calendar-photo-loading-\(count)"
        case .recommended(let recommendation, let data, let count):
            return data == nil
                ? "calendar-photo-rec-nil-\(recommendation.photoLocalIdentifier)-\(count)"
                : "calendar-photo-rec-\(recommendation.photoLocalIdentifier)-\(count)"
        }
    }
}

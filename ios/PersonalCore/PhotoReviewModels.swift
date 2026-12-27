import Foundation

/// Read-only photo-library authorization state presented to the review page.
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
            return "只在本机读取和处理照片，不上传照片或元数据。"
        case .limited:
            return "只读取你选择允许的照片，只在本机处理，不上传。"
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

/// The only persisted recommendation data: local day, local photo identifier, reason and whether
/// the user replaced it. No thumbnails, timestamps or other photo metadata are stored.
public struct PhotoRecommendation: Sendable, Equatable, Hashable {
    public let day: EventCalendarDay
    public let photoLocalIdentifier: String
    public let reason: String
    public let source: PhotoRecommendationSource

    public init(
        day: EventCalendarDay,
        photoLocalIdentifier: String,
        reason: String,
        source: PhotoRecommendationSource
    ) {
        self.day = day
        self.photoLocalIdentifier = photoLocalIdentifier
        self.reason = reason
        self.source = source
    }
}

public enum PhotoRecommendationReason {
    public static let favorite = "你收藏的照片"
    public static let timeNearest = "离当天记录最近"
    public static let sharpest = "当天画面最清晰"
    public static let highestResolution = "当天分辨率最高"
    public static let resolutionKnown = "当天分辨率可确认"
    public static let stableOrder = "当天照片中按稳定顺序选取"
    public static let singlePhoto = "当天唯一的照片"
    public static let userReplaced = "你手动选择的照片"
}

public protocol PhotoRecommendationStore: Sendable {
    func fetchPhotoRecommendations() throws -> [PhotoRecommendation]
    func savePhotoRecommendation(_ recommendation: PhotoRecommendation) throws
    func fetchHiddenPhotoDays() throws -> Set<EventCalendarDay>
    func hidePhotoDay(_ day: EventCalendarDay) throws
    /// Clears every cached photo identifier and reason. Hidden-day flags carry no photo data and remain.
    func clearPhotoRecommendationCache() throws
}

/// Combined local archive seam used by the review page.
public protocol PhotoReviewStore: TimelineStore, PhotoRecommendationStore {}

public enum ReviewPhotoTextCardReason: Equatable, Sendable {
    case unauthorized(PhotoAuthorizationState)
    case hidden
    case noPhotos
}

public enum ReviewDayPhotoState: Equatable, Sendable {
    case loading
    case recommended(PhotoRecommendation, thumbnailData: Data?)
    case textOnly(ReviewPhotoTextCardReason)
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

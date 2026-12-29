import Foundation

public enum PrivacyDataOwnership: String, Codable, Sendable, CaseIterable, Identifiable {
    case ownPersonal = "own_personal"
    case importedSourceCopy = "imported_source_copy"
    case derivedLocalCacheAndPending = "derived_local_cache_and_pending"

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .ownPersonal:
            return "本机自有"
        case .importedSourceCopy:
            return "外来只读来源副本"
        case .derivedLocalCacheAndPending:
            return "派生缓存与待处理任务"
        }
    }

    public var exportRuleSummary: String {
        switch self {
        case .ownPersonal:
            return "包含在个人导出中"
        case .importedSourceCopy:
            return "不混入个人导出"
        case .derivedLocalCacheAndPending:
            return "不混入个人导出"
        }
    }

    public var systemImage: String {
        switch self {
        case .ownPersonal:
            return "person.crop.circle.badge.checkmark"
        case .importedSourceCopy:
            return "square.stack.3d.up"
        case .derivedLocalCacheAndPending:
            return "internaldrive"
        }
    }
}

public enum PrivacyDeletionScope: String, Codable, Sendable, CaseIterable, Identifiable {
    case importedSourcesAndCaches = "imported_sources_and_caches"
    case ownPersonalData = "own_personal_data"
    case allLocalData = "all_local_data"

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .importedSourcesAndCaches:
            return "仅清除本机外来来源副本与派生缓存"
        case .ownPersonalData:
            return "仅清除本机自有原文与结果"
        case .allLocalData:
            return "清除全部本机数据"
        }
    }

    public var detailText: String {
        switch self {
        case .importedSourcesAndCaches:
            return "移除本机已导入的 Persona 空间副本、搜索索引、解析缓存与照片推荐缓存，并断开支出关联；本机自有原文与结果保持不变。"
        case .ownPersonalData:
            return "移除本机自有原文、本地结果、事项、快捷咖啡、收藏、地点、受保护截图附件与待处理分享任务；已导入的外来只读空间保持不变。"
        case .allLocalData:
            return "清除本设备上的全部自有记录、外来只读来源副本、受保护附件、搜索索引、派生缓存与待处理任务。"
        }
    }

    public var systemImage: String {
        switch self {
        case .importedSourcesAndCaches:
            return "externaldrive.badge.minus"
        case .ownPersonalData:
            return "doc.badge.minus"
        case .allLocalData:
            return "trash"
        }
    }
}

public enum PrivacyStorageKind: String, Codable, Sendable, Equatable, Hashable {
    case sqliteTable = "sqlite_table"
    case fileDirectory = "file_directory"
}

public enum PrivacyExportInclusion: String, Codable, Sendable, Equatable, Hashable {
    case included
    case metadataOnly = "metadata_only"
    case userOverridesOnly = "user_overrides_only"
    case excluded
}

public struct PrivacyRegisteredModule: Identifiable, Codable, Sendable, Equatable, Hashable {
    public let id: String
    public let storageKind: PrivacyStorageKind
    public let displayName: String
    public let ownership: PrivacyDataOwnership
    public let exportInclusion: PrivacyExportInclusion
    public let deletionScopes: [PrivacyDeletionScope]
    public let ownershipNote: String

    public init(
        id: String,
        storageKind: PrivacyStorageKind,
        displayName: String,
        ownership: PrivacyDataOwnership,
        exportInclusion: PrivacyExportInclusion,
        deletionScopes: [PrivacyDeletionScope],
        ownershipNote: String
    ) {
        self.id = id
        self.storageKind = storageKind
        self.displayName = displayName
        self.ownership = ownership
        self.exportInclusion = exportInclusion
        self.deletionScopes = deletionScopes
        self.ownershipNote = ownershipNote
    }
}

public struct PrivacyDataCategoryCount: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let displayName: String
    public let ownership: PrivacyDataOwnership
    public let itemCount: Int
    public let unit: String
    public let exportIncluded: Bool
    public let ownershipNote: String

    public init(
        id: String,
        displayName: String,
        ownership: PrivacyDataOwnership,
        itemCount: Int,
        unit: String,
        exportIncluded: Bool,
        ownershipNote: String
    ) {
        self.id = id
        self.displayName = displayName
        self.ownership = ownership
        self.itemCount = itemCount
        self.unit = unit
        self.exportIncluded = exportIncluded
        self.ownershipNote = ownershipNote
    }
}

public struct PrivacyOwnershipInventory: Sendable, Equatable {
    public let categories: [PrivacyDataCategoryCount]
    public let unregisteredSQLiteTables: [String]
    public let wipeEpoch: Int64

    public init(
        categories: [PrivacyDataCategoryCount],
        unregisteredSQLiteTables: [String],
        wipeEpoch: Int64
    ) {
        self.categories = categories
        self.unregisteredSQLiteTables = unregisteredSQLiteTables
        self.wipeEpoch = wipeEpoch
    }

    public var ownCategories: [PrivacyDataCategoryCount] {
        categories.filter { $0.ownership == .ownPersonal }
    }

    public var importedCategories: [PrivacyDataCategoryCount] {
        categories.filter { $0.ownership == .importedSourceCopy }
    }

    public var derivedCategories: [PrivacyDataCategoryCount] {
        categories.filter { $0.ownership == .derivedLocalCacheAndPending }
    }

    public var ownPersonalTotalCount: Int {
        ownCategories.reduce(0) { $0 + $1.itemCount }
    }

    public var importedSourceTotalCount: Int {
        importedCategories.reduce(0) { $0 + $1.itemCount }
    }

    public var derivedCacheAndPendingTotalCount: Int {
        derivedCategories.reduce(0) { $0 + $1.itemCount }
    }

    public var hasUnregisteredTables: Bool {
        !unregisteredSQLiteTables.isEmpty
    }
}

public struct PrivacyDeletionImpactItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let displayName: String
    public let count: Int
    public let unit: String
    public let actionSummary: String

    public init(
        id: String,
        displayName: String,
        count: Int,
        unit: String,
        actionSummary: String
    ) {
        self.id = id
        self.displayName = displayName
        self.count = count
        self.unit = unit
        self.actionSummary = actionSummary
    }
}

public struct PrivacyDeletionPreview: Sendable, Equatable {
    public static let externalBoundaryDisclosureText =
        "本机清除只删除本设备上的副本、附件、索引、缓存和待处理任务；不会删除原 Persona 空间、已导出的离线文件或未联网设备上的副本"

    public let scope: PrivacyDeletionScope
    public let affectedItems: [PrivacyDeletionImpactItem]
    public let preservedSummary: String
    public let externalBoundaryDisclosure: String
    public let unregisteredTables: [String]

    public init(
        scope: PrivacyDeletionScope,
        affectedItems: [PrivacyDeletionImpactItem],
        preservedSummary: String,
        externalBoundaryDisclosure: String = PrivacyDeletionPreview.externalBoundaryDisclosureText,
        unregisteredTables: [String] = []
    ) {
        self.scope = scope
        self.affectedItems = affectedItems
        self.preservedSummary = preservedSummary
        self.externalBoundaryDisclosure = externalBoundaryDisclosure
        self.unregisteredTables = unregisteredTables
    }

    public var hasUnregisteredTables: Bool {
        !unregisteredTables.isEmpty
    }

    public var totalAffectedCount: Int {
        affectedItems.reduce(0) { $0 + $1.count }
    }

    public var hasAnyAffectedData: Bool {
        totalAffectedCount > 0
    }
}

public struct PrivacyDeletionReceipt: Sendable, Equatable {
    public let scope: PrivacyDeletionScope
    public let clearedItems: [PrivacyDeletionImpactItem]
    public let totalClearedCount: Int
    public let previousWipeEpoch: Int64
    public let newWipeEpoch: Int64
    public let completedAt: Date
    public let externalBoundaryDisclosure: String

    public init(
        scope: PrivacyDeletionScope,
        clearedItems: [PrivacyDeletionImpactItem],
        totalClearedCount: Int,
        previousWipeEpoch: Int64,
        newWipeEpoch: Int64,
        completedAt: Date,
        externalBoundaryDisclosure: String = PrivacyDeletionPreview.externalBoundaryDisclosureText
    ) {
        self.scope = scope
        self.clearedItems = clearedItems
        self.totalClearedCount = totalClearedCount
        self.previousWipeEpoch = previousWipeEpoch
        self.newWipeEpoch = newWipeEpoch
        self.completedAt = completedAt
        self.externalBoundaryDisclosure = externalBoundaryDisclosure
    }
}

// MARK: - Portable Personal Archive Export Schema (v1)

public struct ExportedEventVersion: Codable, Sendable, Equatable {
    public let id: String
    public let versionNumber: Int
    public let occurredAtMs: Int64?
    public let originalTimeZoneId: String
    public let originalUtcOffsetSeconds: Int
    public let datePrecision: String
    public let occurredDay: String?
    public let createdAtMs: Int64

    public init(
        id: String,
        versionNumber: Int,
        occurredAtMs: Int64?,
        originalTimeZoneId: String,
        originalUtcOffsetSeconds: Int,
        datePrecision: String,
        occurredDay: String?,
        createdAtMs: Int64
    ) {
        self.id = id
        self.versionNumber = versionNumber
        self.occurredAtMs = occurredAtMs
        self.originalTimeZoneId = originalTimeZoneId
        self.originalUtcOffsetSeconds = originalUtcOffsetSeconds
        self.datePrecision = datePrecision
        self.occurredDay = occurredDay
        self.createdAtMs = createdAtMs
    }
}

public struct ExportedSaveReceipt: Codable, Sendable, Equatable {
    public let id: String
    public let requestId: String
    public let status: String
    public let savedAtMs: Int64

    public init(id: String, requestId: String, status: String, savedAtMs: Int64) {
        self.id = id
        self.requestId = requestId
        self.status = status
        self.savedAtMs = savedAtMs
    }
}

public struct ExportedPersonalEntry: Codable, Sendable, Equatable {
    public let eventId: String
    public let captureId: String
    public let requestId: String
    public let rawText: String
    public let summary: String
    public let occurredAtMs: Int64?
    public let originalTimeZoneId: String
    public let originalUtcOffsetSeconds: Int
    public let receivedAtMs: Int64
    public let currentVersion: Int
    public let versions: [ExportedEventVersion]
    public let receipts: [ExportedSaveReceipt]

    public init(
        eventId: String,
        captureId: String,
        requestId: String,
        rawText: String,
        summary: String,
        occurredAtMs: Int64?,
        originalTimeZoneId: String,
        originalUtcOffsetSeconds: Int,
        receivedAtMs: Int64,
        currentVersion: Int,
        versions: [ExportedEventVersion],
        receipts: [ExportedSaveReceipt]
    ) {
        self.eventId = eventId
        self.captureId = captureId
        self.requestId = requestId
        self.rawText = rawText
        self.summary = summary
        self.occurredAtMs = occurredAtMs
        self.originalTimeZoneId = originalTimeZoneId
        self.originalUtcOffsetSeconds = originalUtcOffsetSeconds
        self.receivedAtMs = receivedAtMs
        self.currentVersion = currentVersion
        self.versions = versions
        self.receipts = receipts
    }
}

public struct ExportedLocalResult: Codable, Sendable, Equatable {
    public let id: String
    public let entryId: String
    public let addRequestId: String
    public let sourceVersionNumber: Int
    public let category: String
    public let valueCents: Int?
    public let cups: Int?
    public let promiseText: String?
    public let state: String
    public let revision: Int
    public let createdAtMs: Int64
    public let updatedAtMs: Int64

    public init(
        id: String,
        entryId: String,
        addRequestId: String,
        sourceVersionNumber: Int,
        category: String,
        valueCents: Int?,
        cups: Int?,
        promiseText: String?,
        state: String,
        revision: Int,
        createdAtMs: Int64,
        updatedAtMs: Int64
    ) {
        self.id = id
        self.entryId = entryId
        self.addRequestId = addRequestId
        self.sourceVersionNumber = sourceVersionNumber
        self.category = category
        self.valueCents = valueCents
        self.cups = cups
        self.promiseText = promiseText
        self.state = state
        self.revision = revision
        self.createdAtMs = createdAtMs
        self.updatedAtMs = updatedAtMs
    }
}

public struct ExportedLocalResultReceipt: Codable, Sendable, Equatable {
    public let id: String
    public let entryId: String
    public let requestId: String
    public let confirmedAtMs: Int64
    public let resultIds: [String]

    public init(id: String, entryId: String, requestId: String, confirmedAtMs: Int64, resultIds: [String]) {
        self.id = id
        self.entryId = entryId
        self.requestId = requestId
        self.confirmedAtMs = confirmedAtMs
        self.resultIds = resultIds
    }
}

public struct ExportedQuickCoffeeLog: Codable, Sendable, Equatable {
    public let id: String
    public let requestId: String
    public let occurredAtMs: Int64
    public let originalTimeZoneId: String
    public let originalUtcOffsetSeconds: Int
    public let occurredDay: String
    public let receivedAtMs: Int64
    public let caffeineMg: Int?
    public let state: String
    public let revision: Int
    public let createdAtMs: Int64
    public let updatedAtMs: Int64

    public init(
        id: String,
        requestId: String,
        occurredAtMs: Int64,
        originalTimeZoneId: String,
        originalUtcOffsetSeconds: Int,
        occurredDay: String,
        receivedAtMs: Int64,
        caffeineMg: Int?,
        state: String,
        revision: Int,
        createdAtMs: Int64,
        updatedAtMs: Int64
    ) {
        self.id = id
        self.requestId = requestId
        self.occurredAtMs = occurredAtMs
        self.originalTimeZoneId = originalTimeZoneId
        self.originalUtcOffsetSeconds = originalUtcOffsetSeconds
        self.occurredDay = occurredDay
        self.receivedAtMs = receivedAtMs
        self.caffeineMg = caffeineMg
        self.state = state
        self.revision = revision
        self.createdAtMs = createdAtMs
        self.updatedAtMs = updatedAtMs
    }
}

public struct ExportedMatterHistoryEvent: Codable, Sendable, Equatable {
    public let id: String
    public let kind: String
    public let fromState: String?
    public let toState: String
    public let detail: String
    public let triggerAtMs: Int64?
    public let waitingOn: String?
    public let occurredAtMs: Int64
    public let originalTimeZoneId: String
    public let originalUtcOffsetSeconds: Int

    public init(
        id: String,
        kind: String,
        fromState: String?,
        toState: String,
        detail: String,
        triggerAtMs: Int64?,
        waitingOn: String?,
        occurredAtMs: Int64,
        originalTimeZoneId: String,
        originalUtcOffsetSeconds: Int
    ) {
        self.id = id
        self.kind = kind
        self.fromState = fromState
        self.toState = toState
        self.detail = detail
        self.triggerAtMs = triggerAtMs
        self.waitingOn = waitingOn
        self.occurredAtMs = occurredAtMs
        self.originalTimeZoneId = originalTimeZoneId
        self.originalUtcOffsetSeconds = originalUtcOffsetSeconds
    }
}

public struct ExportedMatter: Codable, Sendable, Equatable {
    public let id: String
    public let sourceLocalResultId: String
    public let sourceEntryId: String
    public let sourceVersionNumber: Int
    public let title: String
    public let nextStep: String
    public let state: String
    public let triggerAtMs: Int64?
    public let originalTimeZoneId: String
    public let originalUtcOffsetSeconds: Int
    public let waitingOn: String?
    public let terminalReason: String?
    public let pausedReason: String?
    public let revision: Int
    public let createdAtMs: Int64
    public let updatedAtMs: Int64
    public let history: [ExportedMatterHistoryEvent]

    public init(
        id: String,
        sourceLocalResultId: String,
        sourceEntryId: String,
        sourceVersionNumber: Int,
        title: String,
        nextStep: String,
        state: String,
        triggerAtMs: Int64?,
        originalTimeZoneId: String,
        originalUtcOffsetSeconds: Int,
        waitingOn: String?,
        terminalReason: String?,
        pausedReason: String?,
        revision: Int,
        createdAtMs: Int64,
        updatedAtMs: Int64,
        history: [ExportedMatterHistoryEvent]
    ) {
        self.id = id
        self.sourceLocalResultId = sourceLocalResultId
        self.sourceEntryId = sourceEntryId
        self.sourceVersionNumber = sourceVersionNumber
        self.title = title
        self.nextStep = nextStep
        self.state = state
        self.triggerAtMs = triggerAtMs
        self.originalTimeZoneId = originalTimeZoneId
        self.originalUtcOffsetSeconds = originalUtcOffsetSeconds
        self.waitingOn = waitingOn
        self.terminalReason = terminalReason
        self.pausedReason = pausedReason
        self.revision = revision
        self.createdAtMs = createdAtMs
        self.updatedAtMs = updatedAtMs
        self.history = history
    }
}

/// Strictly local link metadata only — NEVER includes imported remote source entry titles, bodies or values.
public struct ExportedSpendLinkMetadata: Codable, Sendable, Equatable {
    public let localResultId: String
    public let sourceId: String?
    public let sourceEntryId: String?
    public let state: String
    public let revision: Int
    public let updatedAtMs: Int64

    public init(
        localResultId: String,
        sourceId: String?,
        sourceEntryId: String?,
        state: String,
        revision: Int,
        updatedAtMs: Int64
    ) {
        self.localResultId = localResultId
        self.sourceId = sourceId
        self.sourceEntryId = sourceEntryId
        self.state = state
        self.revision = revision
        self.updatedAtMs = updatedAtMs
    }
}

public struct ExportedSavedLinkExcerpt: Codable, Sendable, Equatable {
    public let id: String
    public let requestId: String
    public let text: String
    public let receivedAtMs: Int64

    public init(id: String, requestId: String, text: String, receivedAtMs: Int64) {
        self.id = id
        self.requestId = requestId
        self.text = text
        self.receivedAtMs = receivedAtMs
    }
}

public struct ExportedSavedLinkRequest: Codable, Sendable, Equatable {
    public let requestId: String
    public let mode: String
    public let importedAtMs: Int64

    public init(requestId: String, mode: String, importedAtMs: Int64) {
        self.requestId = requestId
        self.mode = mode
        self.importedAtMs = importedAtMs
    }
}

public struct ExportedSavedLink: Codable, Sendable, Equatable {
    public let id: String
    public let url: String
    public let source: String
    public let receivedAtMs: Int64
    public let importedAtMs: Int64
    public let excerpts: [ExportedSavedLinkExcerpt]
    public let requestReceipts: [ExportedSavedLinkRequest]

    public init(
        id: String,
        url: String,
        source: String,
        receivedAtMs: Int64,
        importedAtMs: Int64,
        excerpts: [ExportedSavedLinkExcerpt],
        requestReceipts: [ExportedSavedLinkRequest]
    ) {
        self.id = id
        self.url = url
        self.source = source
        self.receivedAtMs = receivedAtMs
        self.importedAtMs = importedAtMs
        self.excerpts = excerpts
        self.requestReceipts = requestReceipts
    }
}

public struct ExportedScreenshotExtraction: Codable, Sendable, Equatable {
    public let id: String
    public let contentSha256: String
    public let entryId: String
    public let localResultId: String
    public let protectedImagePath: String
    public let amountCents: Int
    public let selectedLabel: String
    public let observations: [ScreenshotTextObservation]
    public let candidates: [ScreenshotAmountCandidate]
    public let ignoredInstructions: [String]
    public let createdAtMs: Int64
    public let updatedAtMs: Int64

    public init(
        id: String,
        contentSha256: String,
        entryId: String,
        localResultId: String,
        protectedImagePath: String,
        amountCents: Int,
        selectedLabel: String,
        observations: [ScreenshotTextObservation],
        candidates: [ScreenshotAmountCandidate],
        ignoredInstructions: [String],
        createdAtMs: Int64,
        updatedAtMs: Int64
    ) {
        self.id = id
        self.contentSha256 = contentSha256
        self.entryId = entryId
        self.localResultId = localResultId
        self.protectedImagePath = protectedImagePath
        self.amountCents = amountCents
        self.selectedLabel = selectedLabel
        self.observations = observations
        self.candidates = candidates
        self.ignoredInstructions = ignoredInstructions
        self.createdAtMs = createdAtMs
        self.updatedAtMs = updatedAtMs
    }
}

public struct ExportedPlace: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let city: String
    public let status: String
    public let firstVisitedDay: String?
    public let savedLinkId: String?
    public let sourceTitle: String
    public let sourceUrl: String
    public let sourceExcerpt: String
    public let linkMarkedUnavailable: Bool
    public let revision: Int
    public let createdAtMs: Int64
    public let updatedAtMs: Int64

    public init(
        id: String,
        name: String,
        city: String,
        status: String,
        firstVisitedDay: String?,
        savedLinkId: String?,
        sourceTitle: String,
        sourceUrl: String,
        sourceExcerpt: String,
        linkMarkedUnavailable: Bool,
        revision: Int,
        createdAtMs: Int64,
        updatedAtMs: Int64
    ) {
        self.id = id
        self.name = name
        self.city = city
        self.status = status
        self.firstVisitedDay = firstVisitedDay
        self.savedLinkId = savedLinkId
        self.sourceTitle = sourceTitle
        self.sourceUrl = sourceUrl
        self.sourceExcerpt = sourceExcerpt
        self.linkMarkedUnavailable = linkMarkedUnavailable
        self.revision = revision
        self.createdAtMs = createdAtMs
        self.updatedAtMs = updatedAtMs
    }
}

public struct ExportedPhotoOverride: Codable, Sendable, Equatable {
    public let day: String
    public let photoLocalIdentifier: String
    public let reasonCode: String
    public let source: String

    public init(day: String, photoLocalIdentifier: String, reasonCode: String, source: String) {
        self.day = day
        self.photoLocalIdentifier = photoLocalIdentifier
        self.reasonCode = reasonCode
        self.source = source
    }
}

public struct ExportedPhotoReviewOverrides: Codable, Sendable, Equatable {
    public let hiddenDays: [String]
    public let userReplacedRecommendations: [ExportedPhotoOverride]

    public init(hiddenDays: [String], userReplacedRecommendations: [ExportedPhotoOverride]) {
        self.hiddenDays = hiddenDays
        self.userReplacedRecommendations = userReplacedRecommendations
    }
}

public struct ExportedEntryReviewMetadata: Codable, Sendable, Equatable {
    public let entryId: String
    public let visibility: String
    public let curation: String
    public let updatedAtMs: Int64

    public init(entryId: String, visibility: String, curation: String, updatedAtMs: Int64) {
        self.entryId = entryId
        self.visibility = visibility
        self.curation = curation
        self.updatedAtMs = updatedAtMs
    }
}

public struct ExportedTodayPinnedCard: Codable, Sendable, Equatable {
    public let cardKey: String
    public let position: Int
    public let isHidden: Bool
    public let updatedAtMs: Int64

    public init(cardKey: String, position: Int, isHidden: Bool, updatedAtMs: Int64) {
        self.cardKey = cardKey
        self.position = position
        self.isHidden = isHidden
        self.updatedAtMs = updatedAtMs
    }
}

public struct ExportedTodayDismissedMatter: Codable, Sendable, Equatable {
    public let matterId: String
    public let dismissedDay: String
    public let createdAtMs: Int64

    public init(matterId: String, dismissedDay: String, createdAtMs: Int64) {
        self.matterId = matterId
        self.dismissedDay = dismissedDay
        self.createdAtMs = createdAtMs
    }
}

public struct ExportedTodayOnThisDayMute: Codable, Sendable, Equatable {
    public let id: String
    public let startDay: String
    public let endDay: String
    public let label: String?
    public let createdAtMs: Int64

    public init(id: String, startDay: String, endDay: String, label: String?, createdAtMs: Int64) {
        self.id = id
        self.startDay = startDay
        self.endDay = endDay
        self.label = label
        self.createdAtMs = createdAtMs
    }
}

public struct ExportedTodayPreferences: Codable, Sendable, Equatable {
    public let pinnedCards: [ExportedTodayPinnedCard]
    public let dismissedMatters: [ExportedTodayDismissedMatter]
    public let onThisDayEnabled: Bool?
    public let onThisDayMuteRanges: [ExportedTodayOnThisDayMute]

    public init(
        pinnedCards: [ExportedTodayPinnedCard] = [],
        dismissedMatters: [ExportedTodayDismissedMatter] = [],
        onThisDayEnabled: Bool? = nil,
        onThisDayMuteRanges: [ExportedTodayOnThisDayMute] = []
    ) {
        self.pinnedCards = pinnedCards
        self.dismissedMatters = dismissedMatters
        self.onThisDayEnabled = onThisDayEnabled
        self.onThisDayMuteRanges = onThisDayMuteRanges
    }

    public var recordCount: Int {
        pinnedCards.count
            + dismissedMatters.count
            + (onThisDayEnabled == nil ? 0 : 1)
            + onThisDayMuteRanges.count
    }
}

public struct ExportedExperimentCaffeineFreeDay: Codable, Sendable, Equatable {
    public let day: String
    public let note: String
    public let createdAtMs: Int64
    public let updatedAtMs: Int64

    public init(day: String, note: String, createdAtMs: Int64, updatedAtMs: Int64) {
        self.day = day
        self.note = note
        self.createdAtMs = createdAtMs
        self.updatedAtMs = updatedAtMs
    }
}

public struct ExportedExperimentCoffeeLinkMetadata: Codable, Sendable, Equatable {
    public let id: String
    public let localKind: String
    public let localId: String
    public let sourceId: String?
    public let sourceEntryId: String?
    public let state: String
    public let revision: Int
    public let updatedAtMs: Int64

    public init(
        id: String,
        localKind: String,
        localId: String,
        sourceId: String?,
        sourceEntryId: String?,
        state: String,
        revision: Int,
        updatedAtMs: Int64
    ) {
        self.id = id
        self.localKind = localKind
        self.localId = localId
        self.sourceId = sourceId
        self.sourceEntryId = sourceEntryId
        self.state = state
        self.revision = revision
        self.updatedAtMs = updatedAtMs
    }
}

public struct ExportedExperimentPreferences: Codable, Sendable, Equatable {
    public let caffeineFreeDays: [ExportedExperimentCaffeineFreeDay]
    public let coffeeEvidenceLinks: [ExportedExperimentCoffeeLinkMetadata]

    public init(
        caffeineFreeDays: [ExportedExperimentCaffeineFreeDay] = [],
        coffeeEvidenceLinks: [ExportedExperimentCoffeeLinkMetadata] = []
    ) {
        self.caffeineFreeDays = caffeineFreeDays
        self.coffeeEvidenceLinks = coffeeEvidenceLinks
    }

    public var recordCount: Int {
        caffeineFreeDays.count + coffeeEvidenceLinks.count
    }
}

public struct ExportedDeviceRepairBindingMetadata: Codable, Sendable, Equatable {
    public let matterId: String
    public let sourceId: String?
    public let sourceEntryId: String?
    public let state: String
    public let revision: Int
    public let createdAtMs: Int64
    public let updatedAtMs: Int64

    public init(
        matterId: String,
        sourceId: String?,
        sourceEntryId: String?,
        state: String,
        revision: Int,
        createdAtMs: Int64,
        updatedAtMs: Int64
    ) {
        self.matterId = matterId
        self.sourceId = sourceId
        self.sourceEntryId = sourceEntryId
        self.state = state
        self.revision = revision
        self.createdAtMs = createdAtMs
        self.updatedAtMs = updatedAtMs
    }
}

public struct ExportedDeviceLifecycleDate: Codable, Sendable, Equatable {
    public let sourceId: String
    public let sourceEntryId: String
    public let startDay: String?
    public let retiredDay: String?
    public let updatedAtMs: Int64

    public init(
        sourceId: String,
        sourceEntryId: String,
        startDay: String?,
        retiredDay: String?,
        updatedAtMs: Int64
    ) {
        self.sourceId = sourceId
        self.sourceEntryId = sourceEntryId
        self.startDay = startDay
        self.retiredDay = retiredDay
        self.updatedAtMs = updatedAtMs
    }
}

public struct ExportedDeviceAssetsData: Codable, Sendable, Equatable {
    public let repairBindings: [ExportedDeviceRepairBindingMetadata]
    public let lifecycleDates: [ExportedDeviceLifecycleDate]

    public init(
        repairBindings: [ExportedDeviceRepairBindingMetadata] = [],
        lifecycleDates: [ExportedDeviceLifecycleDate] = []
    ) {
        self.repairBindings = repairBindings
        self.lifecycleDates = lifecycleDates
    }

    public var recordCount: Int {
        repairBindings.count + lifecycleDates.count
    }
}

/// Strictly metadata-only export for PA-15 spend ask history.
/// NEVER exports imported amounts, totals, merchant titles, coverage summaries, or voucher citations.
public struct ExportedSpendAskMetadata: Codable, Sendable, Equatable {
    public let id: String
    public let requestId: String
    public let question: String
    public let windowKind: String
    public let windowStartDay: String
    public let windowEndDayExclusive: String
    public let windowTimeZoneId: String
    public let status: String
    public let channelVersion: String
    public let createdAtMs: Int64
    public let updatedAtMs: Int64

    public init(
        id: String,
        requestId: String,
        question: String,
        windowKind: String,
        windowStartDay: String,
        windowEndDayExclusive: String,
        windowTimeZoneId: String,
        status: String,
        channelVersion: String,
        createdAtMs: Int64,
        updatedAtMs: Int64
    ) {
        self.id = id
        self.requestId = requestId
        self.question = question
        self.windowKind = windowKind
        self.windowStartDay = windowStartDay
        self.windowEndDayExclusive = windowEndDayExclusive
        self.windowTimeZoneId = windowTimeZoneId
        self.status = status
        self.channelVersion = channelVersion
        self.createdAtMs = createdAtMs
        self.updatedAtMs = updatedAtMs
    }
}

/// Strictly exports currently approved personal preferences and their revisions.
/// Forgotten preferences are deleted from disk and NEVER appear in personal archive exports.
public struct ExportedPreferenceRevision: Codable, Sendable, Equatable {
    public let id: String
    public let revisionNumber: Int
    public let kind: String
    public let previousValue: String?
    public let newValue: String?
    public let previousScope: String?
    public let newScope: String?
    public let previousExpiresOnDay: String?
    public let newExpiresOnDay: String?
    public let note: String
    public let createdAtMs: Int64

    public init(
        id: String,
        revisionNumber: Int,
        kind: String,
        previousValue: String?,
        newValue: String?,
        previousScope: String?,
        newScope: String?,
        previousExpiresOnDay: String?,
        newExpiresOnDay: String?,
        note: String,
        createdAtMs: Int64
    ) {
        self.id = id
        self.revisionNumber = revisionNumber
        self.kind = kind
        self.previousValue = previousValue
        self.newValue = newValue
        self.previousScope = previousScope
        self.newScope = newScope
        self.previousExpiresOnDay = previousExpiresOnDay
        self.newExpiresOnDay = newExpiresOnDay
        self.note = note
        self.createdAtMs = createdAtMs
    }
}

public struct ExportedPersonalPreference: Codable, Sendable, Equatable {
    public let id: String
    public let valueText: String
    public let scope: String
    public let sourceOrigin: String
    public let sourceEntryId: String?
    public let sourceQuote: String?
    public let expiresOnDay: String?
    public let revision: Int
    public let createdAtMs: Int64
    public let updatedAtMs: Int64
    public let revisions: [ExportedPreferenceRevision]

    public init(
        id: String,
        valueText: String,
        scope: String,
        sourceOrigin: String,
        sourceEntryId: String?,
        sourceQuote: String?,
        expiresOnDay: String?,
        revision: Int,
        createdAtMs: Int64,
        updatedAtMs: Int64,
        revisions: [ExportedPreferenceRevision]
    ) {
        self.id = id
        self.valueText = valueText
        self.scope = scope
        self.sourceOrigin = sourceOrigin
        self.sourceEntryId = sourceEntryId
        self.sourceQuote = sourceQuote
        self.expiresOnDay = expiresOnDay
        self.revision = revision
        self.createdAtMs = createdAtMs
        self.updatedAtMs = updatedAtMs
        self.revisions = revisions
    }
}

public struct ExportedResearchBriefCitation: Codable, Sendable, Equatable {
    public let id: String
    public let citationIndex: Int
    public let savedLinkId: String
    public let sourceVersion: Int
    public let sourceTitle: String
    public let quotedSpan: String
    public let utf16Location: Int
    public let utf16Length: Int

    public init(
        id: String,
        citationIndex: Int,
        savedLinkId: String,
        sourceVersion: Int,
        sourceTitle: String,
        quotedSpan: String,
        utf16Location: Int,
        utf16Length: Int
    ) {
        self.id = id
        self.citationIndex = citationIndex
        self.savedLinkId = savedLinkId
        self.sourceVersion = sourceVersion
        self.sourceTitle = sourceTitle
        self.quotedSpan = quotedSpan
        self.utf16Location = utf16Location
        self.utf16Length = utf16Length
    }
}

public struct ExportedResearchBriefParagraph: Codable, Sendable, Equatable {
    public let id: String
    public let paragraphIndex: Int
    public let paragraphKey: String
    public let bodyText: String
    public let citations: [ExportedResearchBriefCitation]

    public init(
        id: String,
        paragraphIndex: Int,
        paragraphKey: String,
        bodyText: String,
        citations: [ExportedResearchBriefCitation]
    ) {
        self.id = id
        self.paragraphIndex = paragraphIndex
        self.paragraphKey = paragraphKey
        self.bodyText = bodyText
        self.citations = citations
    }
}

public struct ExportedResearchBriefVersionSource: Codable, Sendable, Equatable {
    public let id: String
    public let savedLinkId: String
    public let sourceTitle: String
    public let excerptVersion: Int
    public let contentFingerprint: String

    public init(
        id: String,
        savedLinkId: String,
        sourceTitle: String,
        excerptVersion: Int,
        contentFingerprint: String
    ) {
        self.id = id
        self.savedLinkId = savedLinkId
        self.sourceTitle = sourceTitle
        self.excerptVersion = excerptVersion
        self.contentFingerprint = contentFingerprint
    }
}

public struct ExportedResearchBriefVersion: Codable, Sendable, Equatable {
    public let id: String
    public let versionNumber: Int
    public let requestId: String
    public let channelVersion: String
    public let createdAtMs: Int64
    public let sources: [ExportedResearchBriefVersionSource]
    public let paragraphs: [ExportedResearchBriefParagraph]

    public init(
        id: String,
        versionNumber: Int,
        requestId: String,
        channelVersion: String,
        createdAtMs: Int64,
        sources: [ExportedResearchBriefVersionSource],
        paragraphs: [ExportedResearchBriefParagraph]
    ) {
        self.id = id
        self.versionNumber = versionNumber
        self.requestId = requestId
        self.channelVersion = channelVersion
        self.createdAtMs = createdAtMs
        self.sources = sources
        self.paragraphs = paragraphs
    }
}

public struct ExportedResearchBrief: Codable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let currentVersionNumber: Int
    public let createdAtMs: Int64
    public let updatedAtMs: Int64
    public let versions: [ExportedResearchBriefVersion]

    public init(
        id: String,
        title: String,
        currentVersionNumber: Int,
        createdAtMs: Int64,
        updatedAtMs: Int64,
        versions: [ExportedResearchBriefVersion]
    ) {
        self.id = id
        self.title = title
        self.currentVersionNumber = currentVersionNumber
        self.createdAtMs = createdAtMs
        self.updatedAtMs = updatedAtMs
        self.versions = versions
    }
}

public struct ExportedPairedExchangeDeviceMetadata: Codable, Sendable, Equatable {
    public let peerDeviceId: String
    public let displayName: String
    public let state: String
    public let pairedAtMs: Int64
    public let revokedAtMs: Int64?

    public init(
        peerDeviceId: String,
        displayName: String,
        state: String,
        pairedAtMs: Int64,
        revokedAtMs: Int64?
    ) {
        self.peerDeviceId = peerDeviceId
        self.displayName = displayName
        self.state = state
        self.pairedAtMs = pairedAtMs
        self.revokedAtMs = revokedAtMs
    }
}

public struct PersonalArchiveExport: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public let exportedAt: String
    public let completeness: String
    public let excludedBoundaries: [String]
    public let registeredModules: [PrivacyRegisteredModule]
    public let entries: [ExportedPersonalEntry]
    public let localResults: [ExportedLocalResult]
    public let localResultReceipts: [ExportedLocalResultReceipt]
    public let quickCoffeeLogs: [ExportedQuickCoffeeLog]
    public let matters: [ExportedMatter]
    public let spendLinks: [ExportedSpendLinkMetadata]
    public let savedLinks: [ExportedSavedLink]
    public let screenshotExtractions: [ExportedScreenshotExtraction]
    public let places: [ExportedPlace]
    public let photoReviewOverrides: ExportedPhotoReviewOverrides
    public let entryReviewMetadata: [ExportedEntryReviewMetadata]
    public let todayPreferences: ExportedTodayPreferences
    public let experimentPreferences: ExportedExperimentPreferences
    public let deviceAssets: ExportedDeviceAssetsData
    public let spendAskMetadata: [ExportedSpendAskMetadata]
    public let personalPreferences: [ExportedPersonalPreference]
    public let researchBriefs: [ExportedResearchBrief]
    public let pairedExchangeDevices: [ExportedPairedExchangeDeviceMetadata]

    public init(
        schemaVersion: Int = PersonalArchiveExport.currentSchemaVersion,
        exportedAt: String,
        completeness: String = "complete",
        excludedBoundaries: [String] = [
            "imported_source_copies",
            "derived_local_caches",
            "credentials_and_tokens"
        ],
        registeredModules: [PrivacyRegisteredModule],
        entries: [ExportedPersonalEntry],
        localResults: [ExportedLocalResult],
        localResultReceipts: [ExportedLocalResultReceipt],
        quickCoffeeLogs: [ExportedQuickCoffeeLog],
        matters: [ExportedMatter],
        spendLinks: [ExportedSpendLinkMetadata],
        savedLinks: [ExportedSavedLink],
        screenshotExtractions: [ExportedScreenshotExtraction],
        places: [ExportedPlace],
        photoReviewOverrides: ExportedPhotoReviewOverrides,
        entryReviewMetadata: [ExportedEntryReviewMetadata] = [],
        todayPreferences: ExportedTodayPreferences = ExportedTodayPreferences(),
        experimentPreferences: ExportedExperimentPreferences = ExportedExperimentPreferences(),
        deviceAssets: ExportedDeviceAssetsData = ExportedDeviceAssetsData(),
        spendAskMetadata: [ExportedSpendAskMetadata] = [],
        personalPreferences: [ExportedPersonalPreference] = [],
        researchBriefs: [ExportedResearchBrief] = [],
        pairedExchangeDevices: [ExportedPairedExchangeDeviceMetadata] = []
    ) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.completeness = completeness
        self.excludedBoundaries = excludedBoundaries
        self.registeredModules = registeredModules
        self.entries = entries
        self.localResults = localResults
        self.localResultReceipts = localResultReceipts
        self.quickCoffeeLogs = quickCoffeeLogs
        self.matters = matters
        self.spendLinks = spendLinks
        self.savedLinks = savedLinks
        self.screenshotExtractions = screenshotExtractions
        self.places = places
        self.photoReviewOverrides = photoReviewOverrides
        self.entryReviewMetadata = entryReviewMetadata
        self.todayPreferences = todayPreferences
        self.experimentPreferences = experimentPreferences
        self.deviceAssets = deviceAssets
        self.spendAskMetadata = spendAskMetadata
        self.personalPreferences = personalPreferences
        self.researchBriefs = researchBriefs
        self.pairedExchangeDevices = pairedExchangeDevices
    }

    public var totalOwnRecordCount: Int {
        entries.count
            + localResults.count
            + quickCoffeeLogs.count
            + matters.count
            + spendLinks.count
            + savedLinks.count
            + screenshotExtractions.count
            + places.count
            + photoReviewOverrides.hiddenDays.count
            + photoReviewOverrides.userReplacedRecommendations.count
            + entryReviewMetadata.count
            + todayPreferences.recordCount
            + experimentPreferences.recordCount
            + deviceAssets.recordCount
            + spendAskMetadata.count
            + personalPreferences.count
            + researchBriefs.count
            + pairedExchangeDevices.count
    }
}

public struct PersonalExportReceipt: Sendable, Equatable {
    public let schemaVersion: Int
    public let exportedAt: Date
    public let ownEntryCount: Int
    public let totalOwnRecordCount: Int
    public let excludedImportedSourceCount: Int
    public let byteCount: Int
    public let destinationFileName: String?

    public init(
        schemaVersion: Int,
        exportedAt: Date,
        ownEntryCount: Int,
        totalOwnRecordCount: Int,
        excludedImportedSourceCount: Int,
        byteCount: Int,
        destinationFileName: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.ownEntryCount = ownEntryCount
        self.totalOwnRecordCount = totalOwnRecordCount
        self.excludedImportedSourceCount = excludedImportedSourceCount
        self.byteCount = byteCount
        self.destinationFileName = destinationFileName
    }
}

public struct PersonalArchiveExportPayload: Sendable, Equatable {
    public let archive: PersonalArchiveExport
    public let data: Data
    public let excludedImportedSourceCount: Int

    public init(
        archive: PersonalArchiveExport,
        data: Data,
        excludedImportedSourceCount: Int
    ) {
        self.archive = archive
        self.data = data
        self.excludedImportedSourceCount = excludedImportedSourceCount
    }
}

public protocol PrivacyControlStore: Sendable {
    func fetchPrivacyWipeEpoch() throws -> Int64
    func fetchPrivacyInventory(shareQueue: ShareHandoffQueue?) throws -> PrivacyOwnershipInventory
    func buildPersonalArchiveExport() throws -> PersonalArchiveExport
    func encodePersonalArchiveExportJSON() throws -> PersonalArchiveExportPayload
    func exportPersonalArchive(to destinationURL: URL) throws -> PersonalExportReceipt
    func previewDeletion(scope: PrivacyDeletionScope, shareQueue: ShareHandoffQueue?) throws -> PrivacyDeletionPreview
    func confirmDeletion(scope: PrivacyDeletionScope, shareQueue: ShareHandoffQueue?) throws -> PrivacyDeletionReceipt
}

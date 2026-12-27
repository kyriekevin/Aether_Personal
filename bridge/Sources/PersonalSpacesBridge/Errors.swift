import Foundation

public enum BridgeErrorCode: String, Sendable, Codable {
    case invalidArguments = "invalid_arguments"
    case invalidSchema = "invalid_schema"
    case emptyStore = "empty_store"
    case accessDenied = "access_denied"
    case schemaUnavailable = "schema_unavailable"
    case snapshotUnstable = "snapshot_unstable"
    case incompatibleVersion = "incompatible_version"
    case notFound = "not_found"
    case backendError = "backend_error"
    case previewConflict = "preview_conflict"
    case fieldNotWritable = "field_not_writable"
    case confirmationRequired = "confirmation_required"
    case writeOutcomeUnknown = "write_outcome_unknown"
    case compensationConflict = "compensation_conflict"
    case exclusiveCopyRequired = "exclusive_copy_required"

    public var exitCode: Int32 {
        switch self {
        case .invalidArguments: return 2
        case .invalidSchema: return 10
        case .emptyStore: return 11
        case .accessDenied: return 12
        case .schemaUnavailable: return 13
        case .snapshotUnstable: return 14
        case .incompatibleVersion: return 15
        case .notFound: return 16
        case .backendError: return 17
        case .previewConflict: return 18
        case .fieldNotWritable: return 19
        case .confirmationRequired: return 20
        case .writeOutcomeUnknown: return 21
        case .compensationConflict: return 22
        case .exclusiveCopyRequired: return 23
        }
    }
}

public struct BridgeError: Error, Sendable {
    public let code: BridgeErrorCode
    public let message: String
    public let detail: String?

    public init(code: BridgeErrorCode, message: String, detail: String? = nil) {
        self.code = code
        self.message = message
        self.detail = detail
    }
}

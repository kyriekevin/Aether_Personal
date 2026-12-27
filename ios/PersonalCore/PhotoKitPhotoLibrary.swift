import Foundation
import Photos
import UIKit

/// On-device PhotoKit adapter. PhotoKit has no read-only authorization level: `.readWrite` is the
/// only level that permits reading, and read-only behavior is enforced by using only authorization
/// queries, `PHAsset.fetchAssets` and `PHImageManager.requestImage`. This type never calls any
/// PhotoKit change request or modification API, and thumbnail requests never allow network access
/// (`isNetworkAccessAllowed = false`).
public final class PhotoKitPhotoLibrary: PhotoLibraryProviding, @unchecked Sendable {
    public init() {}

    public func authorizationState() -> PhotoAuthorizationState {
        Self.map(PHPhotoLibrary.authorizationStatus(for: .readWrite))
    }

    public func requestAuthorization() async -> PhotoAuthorizationState {
        let status: PHAuthorizationStatus = await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                continuation.resume(returning: status)
            }
        }
        return Self.map(status)
    }

    public func fetchPhotoCandidates() async throws -> [PhotoAssetCandidate] {
        guard authorizationState().isAuthorized else { return [] }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let result = PHAsset.fetchAssets(with: .image, options: options)
        var candidates: [PhotoAssetCandidate] = []
        candidates.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in
            candidates.append(
                PhotoAssetCandidate(
                    localIdentifier: asset.localIdentifier,
                    creationDate: asset.creationDate,
                    pixelWidth: asset.pixelWidth,
                    pixelHeight: asset.pixelHeight,
                    isFavorite: asset.isFavorite
                )
            )
        }
        return candidates
    }

    public func loadThumbnailData(
        forLocalIdentifier localIdentifier: String,
        targetPixelSize: Int
    ) async throws -> Data? {
        guard authorizationState().isAuthorized else { return nil }
        let fetch = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
        guard let asset = fetch.firstObject else { return nil }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .exact
        options.isNetworkAccessAllowed = false
        options.isSynchronous = false
        let targetSize = CGSize(width: targetPixelSize, height: targetPixelSize)
        let once = ResumeOnce<Data?>()
        return try await withCheckedThrowingContinuation { continuation in
            once.arm(continuation)
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: targetSize,
                contentMode: .aspectFit,
                options: options
            ) { image, info in
                if let error = info?[PHImageErrorKey] as? Error {
                    once.resume(throwing: error)
                    return
                }
                if let cancelled = info?[PHImageCancelledKey] as? Bool, cancelled {
                    once.resume(returning: nil)
                    return
                }
                if let degraded = info?[PHImageResultIsDegradedKey] as? Bool, degraded {
                    // Wait for the final high-quality result instead of resuming twice.
                    return
                }
                let data = image?.jpegData(compressionQuality: 0.9)
                once.resume(returning: data)
            }
        }
    }

    private static func map(_ status: PHAuthorizationStatus) -> PhotoAuthorizationState {
        switch status {
        case .authorized:
            return .authorized
        case .limited:
            return .limited
        case .denied:
            return .denied
        case .restricted:
            return .restricted
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .denied
        }
    }
}

private final class ResumeOnce<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    private var finished = false

    func arm(_ continuation: CheckedContinuation<T, Error>) {
        lock.lock()
        defer { lock.unlock() }
        if finished {
            return
        }
        self.continuation = continuation
    }

    func resume(returning value: T) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(returning: value)
    }

    func resume(throwing error: Error) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(throwing: error)
    }
}

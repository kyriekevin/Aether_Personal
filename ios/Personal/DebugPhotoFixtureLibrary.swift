#if DEBUG
import Foundation
import PersonalCore

/// DEBUG-only synthetic photo library seam for UI tests. Reads a local manifest and PNG/JPEG files
/// from the directory passed by `--personal-photo-fixture-dir`; never touches PhotoKit or the real
/// photo library. Every read call is appended to `reads.log` in the same directory so tests can
/// prove that unauthorized states perform zero photo reads.
final class DebugPhotoFixtureLibrary: PhotoLibraryProviding, @unchecked Sendable {
    private let directory: URL
    private let lock = NSLock()

    private struct Manifest: Decodable {
        let assets: [Asset]
    }

    private struct Asset: Decodable {
        let localIdentifier: String
        let creationDate: String?
        let pixelWidth: Int
        let pixelHeight: Int
        let isFavorite: Bool?
        let file: String
    }

    init(directory: URL) {
        self.directory = directory
    }

    func authorizationState() -> PhotoAuthorizationState {
        let raw = (try? String(contentsOf: authorizationURL, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        switch raw {
        case "authorized": return .authorized
        case "limited": return .limited
        case "denied": return .denied
        case "restricted": return .restricted
        default: return .notDetermined
        }
    }

    func requestAuthorization() async -> PhotoAuthorizationState {
        let current = authorizationState()
        guard current == .notDetermined else { return current }
        writeAuthorization("authorized")
        return .authorized
    }

    private func writeAuthorization(_ value: String) {
        lock.lock()
        defer { lock.unlock() }
        _ = try? Data(value.utf8).write(to: authorizationURL, options: [.atomic])
    }

    func fetchPhotoCandidates() async throws -> [PhotoAssetCandidate] {
        logRead("fetch")
        let manifest = try loadManifest()
        return manifest.assets.map { asset in
            PhotoAssetCandidate(
                localIdentifier: asset.localIdentifier,
                creationDate: Self.parseDate(asset.creationDate),
                pixelWidth: asset.pixelWidth,
                pixelHeight: asset.pixelHeight,
                isFavorite: asset.isFavorite ?? false
            )
        }
    }

    func loadThumbnailData(
        forLocalIdentifier localIdentifier: String,
        targetPixelSize: Int
    ) async throws -> Data? {
        logRead("thumbnail \(localIdentifier) \(targetPixelSize)")
        let manifest = try loadManifest()
        guard let asset = manifest.assets.first(where: { $0.localIdentifier == localIdentifier }) else {
            return nil
        }
        let fileURL = directory.appendingPathComponent(asset.file)
        return try? Data(contentsOf: fileURL)
    }

    private var authorizationURL: URL {
        directory.appendingPathComponent("authorization.txt")
    }

    private func loadManifest() throws -> Manifest {
        let url = directory.appendingPathComponent("manifest.json")
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(Manifest.self, from: data)
    }

    private func logRead(_ line: String) {
        lock.lock()
        defer { lock.unlock() }
        let url = directory.appendingPathComponent("reads.log")
        let lineData = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: lineData)
        } else {
            try? lineData.write(to: url)
        }
    }

    private static func parseDate(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: text) {
            return date
        }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }
}
#endif

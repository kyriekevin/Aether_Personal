#if DEBUG
import Foundation

/// DEBUG-only synthetic screenshot fixture provider for UI tests and AC4 recording.
/// Reads a local manifest + synthetic 1080p PNG files from `--personal-screenshot-fixture-dir`;
/// NEVER accesses PhotoKit or the user's real photo album. Excluded completely from Release builds.
struct DebugScreenshotFixtureItem: Identifiable, Decodable, Equatable {
    let id: String
    let title: String
    let file: String
    let action: String
}

struct DebugScreenshotFixtureProvider {
    let directory: URL
    let items: [DebugScreenshotFixtureItem]

    private struct Manifest: Decodable {
        let fixtures: [DebugScreenshotFixtureItem]
    }

    init?(directory: URL) {
        let manifestURL = directory.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestURL),
              let decoded = try? JSONDecoder().decode(Manifest.self, from: data),
              !decoded.fixtures.isEmpty else {
            return nil
        }
        self.directory = directory
        self.items = decoded.fixtures
    }

    func loadImageData(for item: DebugScreenshotFixtureItem) -> Data? {
        guard !item.file.isEmpty else { return nil }
        let fileURL = directory.appendingPathComponent(item.file)
        return try? Data(contentsOf: fileURL)
    }
}
#endif

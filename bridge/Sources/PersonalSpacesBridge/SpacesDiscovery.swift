import Foundation
import Darwin

/// Strict `major.minor.patch` semantic version (no prerelease/build suffixes).
public struct SemanticVersion: Comparable, Equatable, Sendable {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(major: Int, minor: Int, patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }

    private static func parseNumericComponent(_ part: Substring) -> Int? {
        guard !part.isEmpty else { return nil }
        if part.count > 1 && part.first == "0" { return nil }
        for scalar in part.unicodeScalars {
            guard scalar.value >= 0x30 && scalar.value <= 0x39 else { return nil }
        }
        return Int(part)
    }

    /// Parses strict `major.minor.patch` only (rejects prerelease/build suffixes and leading zeros).
    public static func parse(_ raw: String) -> SemanticVersion? {
        guard !raw.isEmpty else { return nil }
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let major = parseNumericComponent(parts[0]),
              let minor = parseNumericComponent(parts[1]),
              let patch = parseNumericComponent(parts[2]) else {
            return nil
        }
        return SemanticVersion(major: major, minor: minor, patch: patch)
    }
}

extension SpacesMCPClient {
    /// Returns the real OS user home directory via `getpwuid(getuid())`, independent of `$HOME`.
    public static func realUserHomeDirectory() -> String {
        if let pw = getpwuid(getuid()), let homeCStr = pw.pointee.pw_dir {
            let path = String(cString: homeCStr)
            if !path.isEmpty {
                return path
            }
        }
        return NSHomeDirectory()
    }

    /// Expands a leading `~` or `~/` against `realUserHomeDirectory()` (not `$HOME`).
    public static func expandTildeAgainstRealHome(_ rawPath: String) -> String {
        let home = realUserHomeDirectory()
        if rawPath == "~" {
            return home
        }
        if rawPath.hasPrefix("~/") {
            let trimmedHome = home.hasSuffix("/") ? String(home.dropLast()) : home
            return trimmedHome + String(rawPath.dropFirst(1))
        }
        return rawPath
    }

    public static var defaultInstalledSpacesRootURL: URL {
        URL(fileURLWithPath: realUserHomeDirectory())
            .appendingPathComponent(".persona/extensions/installed/spaces", isDirectory: true)
    }

    /// Checks via POSIX `stat()` that `path` resolves to an executable regular file (`S_IFREG`),
    /// rejecting directories, FIFOs, sockets, device nodes, and broken symlinks.
    static func isExecutableRegularFile(atPath path: String) -> Bool {
        guard !path.isEmpty else { return false }
        var st = stat()
        guard stat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
            return false
        }
        return FileManager.default.isExecutableFile(atPath: path)
    }

    /// Discovers the highest strict-SemVer (`major.minor.patch`) installed Spaces binary under `root`.
    /// Never falls back to raw `spaces.json` or `~/.persona/extensions/data`.
    public static func resolveDefaultSpacesBinaryPath(inInstalledSpacesRoot root: URL) throws -> String {
        let fm = FileManager.default
        var rootIsDir: ObjCBool = false
        guard fm.fileExists(atPath: root.path, isDirectory: &rootIsDir), rootIsDir.boolValue else {
            throw BridgeError(
                code: .backendError,
                message: "未找到已安装的 Spaces 目录，请安装 Spaces 扩展或通过 --spaces-bin / PERSONA_SPACES_BIN 指定路径",
                detail: Self.redactPaths(root.path)
            )
        }

        let entries: [URL]
        do {
            entries = try fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
        } catch {
            throw BridgeError(
                code: .backendError,
                message: "无法读取已安装的 Spaces 目录，请通过 --spaces-bin / PERSONA_SPACES_BIN 指定路径",
                detail: Self.redactPaths(root.path)
            )
        }

        var best: (version: SemanticVersion, path: String)?
        for entry in entries {
            var entryIsDir: ObjCBool = false
            guard fm.fileExists(atPath: entry.path, isDirectory: &entryIsDir), entryIsDir.boolValue else {
                continue
            }
            guard let version = SemanticVersion.parse(entry.lastPathComponent) else {
                continue
            }
            let candidate = entry
                .appendingPathComponent("bin", isDirectory: true)
                .appendingPathComponent("spaces-darwin-arm64")
                .path
            guard isExecutableRegularFile(atPath: candidate) else {
                continue
            }
            if best == nil || version > best!.version {
                best = (version, candidate)
            }
        }

        guard let best else {
            throw BridgeError(
                code: .backendError,
                message: "未在已安装目录中找到可执行的 Spaces 程序，请安装 Spaces 扩展或通过 --spaces-bin / PERSONA_SPACES_BIN 指定路径",
                detail: Self.redactPaths(root.path)
            )
        }
        return best.path
    }

    /// Resolves the default Spaces binary path with precedence:
    /// 1) `PERSONA_SPACES_BIN` environment variable (when non-empty; leading `~` expanded against real OS home)
    /// 2) Highest SemVer executable under `<realUserHome>/.persona/extensions/installed/spaces/<ver>/bin/spaces-darwin-arm64`
    public static func resolveDefaultSpacesBinaryPath(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws -> String {
        if let envBin = environment["PERSONA_SPACES_BIN"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envBin.isEmpty {
            return expandTildeAgainstRealHome(envBin)
        }
        return try resolveDefaultSpacesBinaryPath(inInstalledSpacesRoot: defaultInstalledSpacesRootURL)
    }
}

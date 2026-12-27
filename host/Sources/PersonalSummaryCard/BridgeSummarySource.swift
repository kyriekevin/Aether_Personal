import Foundation

private final class ProcessBox: @unchecked Sendable {
    let process: Process

    init(_ process: Process) {
        self.process = process
    }
}

public struct BridgeSummarySource: SummarySource {
    public let timeoutSeconds: TimeInterval

    public init(timeoutSeconds: TimeInterval = 4) {
        self.timeoutSeconds = timeoutSeconds
    }

    public func fetch(config: SummaryCardConfig, childHome: String) -> FetchOutcome {
        guard FileManager.default.isExecutableFile(atPath: config.bridgePath) else {
            return .unavailable
        }
        try? FileManager.default.createDirectory(atPath: childHome, withIntermediateDirectories: true)

        var arguments = ["categories", "--data", config.dataDir, "--format", "json"]
        if !config.spacesBin.isEmpty {
            arguments += ["--spaces-bin", config.spacesBin]
        }
        for pair in config.allowedPairs {
            arguments += ["--allow", pair.rawValue]
        }
        if !config.clock.isEmpty {
            arguments += ["--clock", config.clock]
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: config.bridgePath)
        process.arguments = arguments
        process.environment = [
            "PATH": "/usr/bin:/bin",
            "HOME": childHome,
            "TMPDIR": childHome
        ]
        process.currentDirectoryURL = URL(fileURLWithPath: childHome)
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        do {
            try process.run()
        } catch {
            return .unavailable
        }

        let box = ProcessBox(process)
        let timeoutItem = DispatchWorkItem {
            if box.process.isRunning {
                box.process.terminate()
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeoutSeconds, execute: timeoutItem)

        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        _ = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timeoutItem.cancel()

        var root: [String: Any]?
        if let parsed = try? JSONSerialization.jsonObject(with: outData) as? [String: Any] {
            root = parsed
        }
        if let errorObj = root?["error"] as? [String: Any],
           let code = errorObj["code"] as? String,
           code == "access_denied" {
            return .permissionDenied
        }
        if process.terminationStatus == 12 {
            return .permissionDenied
        }
        guard process.terminationReason == .exit, process.terminationStatus == 0,
              let root,
              let categoriesRaw = root["categories"] as? [[String: Any]],
              let observedAt = root["observed_at"] as? String,
              !observedAt.isEmpty else {
            return .unavailable
        }

        var categories: [CategorySummary] = []
        for item in categoriesRaw {
            guard let spaceId = item["space_id"] as? String,
                  let categoryKey = item["category_key"] as? String,
                  let categoryName = item["category_name"] as? String,
                  let countNumber = item["count"] as? NSNumber else {
                return .unavailable
            }
            categories.append(CategorySummary(
                spaceId: spaceId,
                categoryKey: categoryKey,
                categoryName: categoryName,
                count: countNumber.intValue
            ))
        }
        return .snapshot(SummarySnapshot(categories: categories, observedAt: observedAt))
    }
}

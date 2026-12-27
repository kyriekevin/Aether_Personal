import Foundation
import PersonalSummaryCard

let stdout = FileHandle.standardOutput

func send(_ object: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: object, options: []) else { return }
    var line = data
    line.append(0x0A)
    stdout.write(line)
}

func errorResponse(id: Any, code: String, message: String) -> [String: Any] {
    ["id": id, "error": ["code": code, "message": message]]
}

var service: SummaryService?
var loadedConfig: [String: String] = [:]
var manifestObject: Any?

@MainActor
func loadManifest() -> Any? {
    if let manifestObject { return manifestObject }
    var candidates: [String] = []
    if let dir = ProcessInfo.processInfo.environment["PERSONA_EXTENSION_DIR"], !dir.isEmpty {
        candidates.append(dir + "/persona-extension.json")
    }
    let exeURL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    candidates.append(
        exeURL.deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("persona-extension.json").path
    )
    for candidate in candidates {
        if let data = try? Data(contentsOf: URL(fileURLWithPath: candidate)),
           let object = try? JSONSerialization.jsonObject(with: data) {
            manifestObject = object
            return object
        }
    }
    return nil
}

while let line = readLine(strippingNewline: true) {
    if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
    guard let data = line.data(using: .utf8),
          let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        continue
    }
    let id = message["id"] ?? NSNull()
    let method = message["method"] as? String ?? ""
    let params = message["params"] as? [String: Any] ?? [:]

    switch method {
    case "initialize":
        if let configObj = params["config"] as? [String: Any] {
            loadedConfig = [:]
            for (key, value) in configObj {
                if let string = value as? String {
                    loadedConfig[key] = string
                }
            }
        }
        let extensionInfo = params["extension"] as? [String: Any] ?? [:]
        let dataDir = (extensionInfo["data_dir"] as? String)
            ?? ProcessInfo.processInfo.environment["PERSONA_EXTENSION_DATA"]
            ?? ""
        if let existing = service {
            existing.updateConfiguration(loadedConfig)
        } else {
            service = SummaryService(
                rawConfig: loadedConfig,
                extensionDataDir: dataDir,
                source: BridgeSummarySource()
            )
        }
        send([
            "id": id,
            "result": [
                "protocol": 1,
                "id": "personal-summary",
                "version": "0.1.0"
            ]
        ])
    case "manifest":
        if let manifest = loadManifest() {
            send(["id": id, "result": manifest])
        } else {
            send(errorResponse(id: id, code: "no_capability", message: "manifest file not available"))
        }
    case "ping":
        send(["id": id, "result": [:]])
    case "ui.render":
        let contribution = params["contribution"] as? String ?? ""
        guard let service else {
            send(errorResponse(id: id, code: "not_initialized", message: "not initialized"))
            continue
        }
        guard contribution == "summary" || contribution == "summary-card" else {
            send(errorResponse(id: id, code: "no_contribution", message: "unknown contribution"))
            continue
        }
        let view = service.render(contribution: contribution)
        send(["id": id, "result": view.toAny()])
    case "ui.action":
        let contribution = params["contribution"] as? String ?? ""
        let action = params["action"] as? String ?? ""
        guard let service else {
            send(errorResponse(id: id, code: "not_initialized", message: "not initialized"))
            continue
        }
        guard contribution == "summary" || contribution == "summary-card" else {
            send(errorResponse(id: id, code: "no_contribution", message: "unknown contribution"))
            continue
        }
        if action == "refresh" {
            let view = service.render(contribution: contribution)
            send(["id": id, "result": ["view": view.toAny()]])
        } else {
            send(["id": id, "result": [:]])
        }
    default:
        send(errorResponse(id: id, code: "unknown_method", message: "unknown method \(method)"))
    }
}

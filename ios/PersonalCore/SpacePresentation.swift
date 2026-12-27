import Foundation

/// Shared read-only space copy and value formatting so the space list, preview and detail
/// screens describe the same source, scope and snapshot wording consistently.
public enum SpacePresentation {
    public static let headerDisclaimer = "从 Mac 导出的受限合成空间包。文件副本由用户管理，不是实时同步；确认后仅在本机离线保存所选分类与字段。"
    public static let previewSnapshotNote = "这是文件副本快照，文件副本由用户管理；不是实时同步。确认后仅在本机离线保存以下范围。"
    public static let snapshotNote = "文件副本由用户管理，不是实时同步。"
    public static let detailSnapshotNote = "文件副本由用户管理，这是快照，不是实时同步。"
    public static let staleBanner = "已过期：最近一次刷新未成功，仍显示上次导入的内容"

    public static func fieldsList(_ fields: [String]) -> String {
        fields.isEmpty ? "无" : fields.joined(separator: "、")
    }

    public static func formattedValues(_ values: [String: PackageValue]) -> String {
        values.keys.sorted().map { key in
            "\(key): \(values[key]?.displayString ?? "（空）")"
        }.joined(separator: " · ")
    }
}

extension SpacePackageCategory {
    public var displayName: String {
        "\(categoryName)（\(categoryKey)）"
    }

    public var fieldsText: String {
        SpacePresentation.fieldsList(fields)
    }

    /// Scope description shown on source cards and detail headers.
    public var scopeLine: String {
        "范围：\(displayName) · 填写项：\(fieldsText)"
    }
}

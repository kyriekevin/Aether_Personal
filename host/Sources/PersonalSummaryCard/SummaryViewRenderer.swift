import Foundation

public enum SummaryViewRenderer {
    private static let title = "Personal 摘要"
    private static let unavailableText = "数据源暂不可用"
    private static let staleNote = "数据源暂不可用，显示上次摘要"
    private static let permissionDeniedText = "未授权，不显示数量"
    private static let emptyText = "无可显示的已授权分类"
    private static let captionText = "只读摘要，仅含已授权分类"
    private static let maxStatsPerGrid = 6

    public static func view(for presentation: SummaryPresentation, contribution: String) -> JSONValue {
        contribution == "summary" ? pageView(presentation) : cardView(presentation)
    }

    public static func cardView(_ presentation: SummaryPresentation) -> JSONValue {
        JSONValue.object([
            "sections": .array([
                section(title: title, items: cardItems(for: presentation))
            ])
        ])
    }

    public static func pageView(_ presentation: SummaryPresentation) -> JSONValue {
        JSONValue.object([
            "title": .string(title),
            "sections": .array(pageSections(for: presentation))
        ])
    }

    private static func cardItems(for presentation: SummaryPresentation) -> [JSONValue] {
        switch presentation {
        case .fresh(let snapshot):
            return snapshotCardItems(snapshot, stale: false)
        case .stale(let snapshot):
            return snapshotCardItems(snapshot, stale: true)
        case .unavailable:
            return [textItem(unavailableText)]
        case .permissionDenied:
            return [textItem(permissionDeniedText)]
        }
    }

    private static func pageSections(for presentation: SummaryPresentation) -> [JSONValue] {
        switch presentation {
        case .fresh(let snapshot):
            return snapshotPageSections(snapshot, stale: false)
        case .stale(let snapshot):
            return snapshotPageSections(snapshot, stale: true)
        case .unavailable:
            return [statusSection(unavailableText)]
        case .permissionDenied:
            return [statusSection(permissionDeniedText)]
        }
    }

    private static func snapshotCardItems(_ snapshot: SummarySnapshot, stale: Bool) -> [JSONValue] {
        var items: [JSONValue] = []
        if snapshot.categories.isEmpty {
            items.append(textItem(emptyText))
        } else {
            let timeDetail = "观测时间：\(snapshot.observedAt.displayText)"
            let detail = stale ? "旧值 · \(timeDetail)" : timeDetail
            let stats = snapshot.categories.prefix(maxStatsPerGrid).map { category in
                JSONValue.object([
                    "label": .string(category.categoryName),
                    "value": .string(String(category.count)),
                    "detail": .string(detail)
                ])
            }
            items.append(.object([
                "type": .string("stat_grid"),
                "stats": .array(Array(stats))
            ]))
            let overflow = snapshot.categories.dropFirst(maxStatsPerGrid)
            if !overflow.isEmpty {
                let listed = overflow.map { "\($0.categoryName) \($0.count)" }.joined(separator: "、")
                items.append(textItem("另有 \(overflow.count) 个已授权分类：\(listed)"))
            }
        }
        if stale {
            items.append(textItem(staleNote))
        }
        return items
    }

    private static func snapshotPageSections(_ snapshot: SummarySnapshot, stale: Bool) -> [JSONValue] {
        var rows: [JSONValue] = snapshot.categories.map { category in
            .object([
                "type": .string("row"),
                "title": .string(category.categoryName),
                "value": .string(String(category.count))
            ])
        }
        if rows.isEmpty {
            rows.append(textItem(emptyText))
        }
        let timeLabel = stale ? "数据源暂不可用 · 旧值观测时间：" : "观测时间："
        let infoItems: [JSONValue] = [
            textItem(timeLabel + snapshot.observedAt.displayText),
            textItem(captionText, style: "caption"),
            refreshButton()
        ]
        return [
            section(title: "已授权分类", items: rows),
            section(items: infoItems)
        ]
    }

    private static func statusSection(_ status: String) -> JSONValue {
        section(items: [
            textItem(status),
            textItem(captionText, style: "caption"),
            refreshButton()
        ])
    }

    private static func section(title: String? = nil, items: [JSONValue]) -> JSONValue {
        var object: [String: JSONValue] = ["items": .array(items)]
        if let title {
            object["title"] = .string(title)
        }
        return .object(object)
    }

    private static func textItem(_ text: String, style: String? = nil) -> JSONValue {
        var object: [String: JSONValue] = [
            "type": .string("text"),
            "text": .string(text)
        ]
        if let style {
            object["style"] = .string(style)
        }
        return .object(object)
    }

    private static func refreshButton() -> JSONValue {
        .object([
            "type": .string("button"),
            "title": .string("刷新"),
            "action": .object(["id": .string("refresh")])
        ])
    }
}

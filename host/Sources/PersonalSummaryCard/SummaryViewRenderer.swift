import Foundation

public enum SummaryViewRenderer {
    public static func view(for presentation: SummaryPresentation, contribution: String) -> JSONValue {
        contribution == "summary" ? pageView(presentation) : cardView(presentation)
    }

    public static func cardView(_ presentation: SummaryPresentation) -> JSONValue {
        switch presentation {
        case .fresh(let snapshot):
            return JSONValue.object([
                "sections": .array([
                    .object([
                        "title": .string("Personal 摘要"),
                        "items": .array(cardItems(for: snapshot, detailPrefix: ""))
                    ])
                ])
            ])
        case .stale(let snapshot):
            var items = cardItems(for: snapshot, detailPrefix: "旧值 · ")
            items.append(.object([
                "type": .string("text"),
                "text": .string("数据源暂不可用，显示上次摘要")
            ]))
            return JSONValue.object([
                "sections": .array([
                    .object([
                        "title": .string("Personal 摘要"),
                        "items": .array(items)
                    ])
                ])
            ])
        case .unavailable:
            return JSONValue.object([
                "sections": .array([
                    .object([
                        "title": .string("Personal 摘要"),
                        "items": .array([
                            .object([
                                "type": .string("text"),
                                "text": .string("数据源暂不可用")
                            ])
                        ])
                    ])
                ])
            ])
        case .permissionDenied:
            return JSONValue.object([
                "sections": .array([
                    .object([
                        "title": .string("Personal 摘要"),
                        "items": .array([
                            .object([
                                "type": .string("text"),
                                "text": .string("未授权，不显示数量")
                            ])
                        ])
                    ])
                ])
            ])
        }
    }

    public static func pageView(_ presentation: SummaryPresentation) -> JSONValue {
        switch presentation {
        case .fresh(let snapshot):
            return JSONValue.object([
                "title": .string("Personal 摘要"),
                "sections": .array(pageSections(for: snapshot, staleNote: nil))
            ])
        case .stale(let snapshot):
            return JSONValue.object([
                "title": .string("Personal 摘要"),
                "sections": .array(pageSections(for: snapshot, staleNote: "数据源暂不可用 · 观测时间（旧值）：\(snapshot.observedAt)"))
            ])
        case .unavailable:
            return JSONValue.object([
                "title": .string("Personal 摘要"),
                "sections": .array([
                    .object([
                        "items": .array([
                            .object([
                                "type": .string("text"),
                                "text": .string("数据源暂不可用")
                            ]),
                            .object([
                                "type": .string("text"),
                                "style": .string("caption"),
                                "text": .string("只读摘要，仅含已授权分类")
                            ]),
                            .object([
                                "type": .string("button"),
                                "title": .string("刷新"),
                                "action": .object(["id": .string("refresh")])
                            ])
                        ])
                    ])
                ])
            ])
        case .permissionDenied:
            return JSONValue.object([
                "title": .string("Personal 摘要"),
                "sections": .array([
                    .object([
                        "items": .array([
                            .object([
                                "type": .string("text"),
                                "text": .string("未授权，不显示数量")
                            ]),
                            .object([
                                "type": .string("text"),
                                "style": .string("caption"),
                                "text": .string("只读摘要，仅含已授权分类")
                            ]),
                            .object([
                                "type": .string("button"),
                                "title": .string("刷新"),
                                "action": .object(["id": .string("refresh")])
                            ])
                        ])
                    ])
                ])
            ])
        }
    }

    private static func cardItems(for snapshot: SummarySnapshot, detailPrefix: String) -> [JSONValue] {
        if snapshot.categories.isEmpty {
            return [
                .object([
                    "type": .string("text"),
                    "text": .string("无可显示的已授权分类")
                ])
            ]
        }
        let stats: [JSONValue] = snapshot.categories.prefix(6).map { category in
            .object([
                "label": .string(category.categoryName),
                "value": .string(String(category.count)),
                "detail": .string(detailPrefix + snapshot.observedAt)
            ])
        }
        return [
            .object([
                "type": .string("stat_grid"),
                "stats": .array(stats)
            ])
        ]
    }

    private static func pageSections(for snapshot: SummarySnapshot, staleNote: String?) -> [JSONValue] {
        var rows: [JSONValue] = snapshot.categories.map { category in
            .object([
                "type": .string("row"),
                "title": .string(category.categoryName),
                "subtitle": .string("\(category.spaceId):\(category.categoryKey)"),
                "value": .string(String(category.count))
            ])
        }
        if rows.isEmpty {
            rows.append(.object([
                "type": .string("text"),
                "text": .string("无可显示的已授权分类")
            ]))
        }
        let timeText = staleNote ?? "观测时间：\(snapshot.observedAt)"
        let infoItems: [JSONValue] = [
            .object([
                "type": .string("text"),
                "text": .string(timeText)
            ]),
            .object([
                "type": .string("text"),
                "style": .string("caption"),
                "text": .string("只读摘要，仅含已授权分类")
            ]),
            .object([
                "type": .string("button"),
                "title": .string("刷新"),
                "action": .object(["id": .string("refresh")])
            ])
        ]
        return [
            .object([
                "title": .string("已授权分类"),
                "items": .array(rows)
            ]),
            .object([
                "items": .array(infoItems)
            ])
        ]
    }
}

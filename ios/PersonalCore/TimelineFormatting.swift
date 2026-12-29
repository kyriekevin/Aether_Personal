import Foundation

public enum EventOccurrenceTextStyle: Sendable {
    /// Full occurrence label, e.g. `2026-12-25 23:55`, `2026-12-20`, or `无日期`.
    case full
    /// Compact row label: time only for timed records, never a fabricated 00:00.
    case rowTime
    /// Editor/summary label, e.g. `2026-12-20（仅日期）`.
    case summary
}

extension EventOccurrence {
    public func displayText(style: EventOccurrenceTextStyle, timeZone: EventTimeZone) -> String {
        switch self {
        case .instant(let date):
            switch style {
            case .full, .summary:
                return timeZone.format(date, pattern: "yyyy-MM-dd HH:mm")
            case .rowTime:
                return timeZone.format(date, pattern: "HH:mm")
            }
        case .dateOnly(let day):
            switch style {
            case .full:
                return day.isoString
            case .rowTime:
                return "仅日期"
            case .summary:
                return "\(day.isoString)（仅日期）"
            }
        case .undated:
            return "无日期"
        }
    }
}

extension TimelineEntry {
    public var fullOccurredText: String {
        occurrence.displayText(style: .full, timeZone: originalTimeZone)
    }

    public var rowTimeText: String {
        occurrence.displayText(style: .rowTime, timeZone: originalTimeZone)
    }

    public var originalOccurredText: String {
        originalOccurrence.displayText(style: .full, timeZone: originalTimeZone)
    }

    public var receivedText: String {
        originalTimeZone.format(receivedAt, pattern: "yyyy-MM-dd HH:mm")
    }

    public var timeZoneText: String {
        originalTimeZone.displayText
    }

    public var versionText: String {
        if isCorrected {
            return "已改日期 · 第 \(currentVersionNumber) 版"
        }
        if wasRevertedToOriginal {
            return "已撤回修改 · 原始版本"
        }
        return "原始版本"
    }
}

import Foundation

@MainActor
public enum TimelinePresentation {
    private static let gregorianCalendar = Calendar(identifier: .gregorian)
    private static let zhLocale = Locale(identifier: "zh_Hans_CN")
    private static var formatterCache: [String: DateFormatter] = [:]
    private static let weekdayNames = ["一", "二", "三", "四", "五", "六", "日"]

    public static func resolvedTimeZone(id: String, utcOffsetSeconds: Int) -> TimeZone {
        TimeZone(identifier: id) ?? TimeZone(secondsFromGMT: utcOffsetSeconds) ?? .current
    }

    public static func fullOccurredText(for entry: TimelineEntry) -> String {
        fullOccurredText(
            for: entry.occurrence,
            timeZoneId: entry.originalTimeZoneId,
            utcOffsetSeconds: entry.originalUtcOffsetSeconds
        )
    }

    public static func fullOccurredText(
        for occurrence: EventOccurrence,
        timeZoneId: String,
        utcOffsetSeconds: Int
    ) -> String {
        switch occurrence {
        case .instant(let date):
            return format(date: date, timeZoneId: timeZoneId, utcOffsetSeconds: utcOffsetSeconds, pattern: "yyyy-MM-dd HH:mm")
        case .dateOnly(let day):
            return day.isoString
        case .undated:
            return "无日期"
        }
    }

    /// Compact row label: time only for timed records, never a fabricated 00:00 for pure dates.
    public static func timeText(for entry: TimelineEntry) -> String {
        switch entry.occurrence {
        case .instant(let date):
            return format(
                date: date,
                timeZoneId: entry.originalTimeZoneId,
                utcOffsetSeconds: entry.originalUtcOffsetSeconds,
                pattern: "HH:mm"
            )
        case .dateOnly:
            return "仅日期"
        case .undated:
            return "无日期"
        }
    }

    public static func receivedText(for entry: TimelineEntry) -> String {
        format(
            date: entry.receivedAt,
            timeZoneId: entry.originalTimeZoneId,
            utcOffsetSeconds: entry.originalUtcOffsetSeconds,
            pattern: "yyyy-MM-dd HH:mm"
        )
    }

    public static func timeZoneText(for entry: TimelineEntry) -> String {
        let sign = entry.originalUtcOffsetSeconds >= 0 ? "+" : "-"
        let absSeconds = abs(entry.originalUtcOffsetSeconds)
        let hours = absSeconds / 3600
        let minutes = (absSeconds % 3600) / 60
        let offset = String(format: "UTC%@%02d:%02d", sign, hours, minutes)
        return "\(entry.originalTimeZoneId) (\(offset))"
    }

    public static func versionText(for entry: TimelineEntry) -> String {
        if entry.isCorrected {
            return "已修正 · 第 \(entry.currentVersionNumber) 版"
        }
        if entry.wasRevertedToOriginal {
            return "已撤销修正 · 原始版本"
        }
        return "原始版本"
    }

    public static func monthTitle(for month: EventMonth) -> String {
        month.title
    }

    public static func weekdayShort(for day: EventCalendarDay) -> String {
        let index = min(max(day.weekdayMondayFirst, 1), 7) - 1
        return weekdayNames[index]
    }

    public static func dayTitle(for day: EventCalendarDay) -> String {
        "\(day.year)年\(day.month)月\(day.day)日 周\(weekdayShort(for: day))"
    }

    public static func occurrenceSummary(
        _ occurrence: EventOccurrence?,
        now: Date,
        timeZone: TimeZone
    ) -> String {
        if let occurrence {
            return occurrenceText(
                occurrence,
                timeZoneId: timeZone.identifier,
                utcOffsetSeconds: timeZone.secondsFromGMT(for: now)
            )
        }
        return format(date: now, timeZoneId: timeZone.identifier, utcOffsetSeconds: timeZone.secondsFromGMT(for: now), pattern: "yyyy-MM-dd HH:mm") + "（现在）"
    }

    public static func occurrenceText(
        _ occurrence: EventOccurrence,
        timeZoneId: String,
        utcOffsetSeconds: Int
    ) -> String {
        switch occurrence {
        case .instant(let date):
            return format(date: date, timeZoneId: timeZoneId, utcOffsetSeconds: utcOffsetSeconds, pattern: "yyyy-MM-dd HH:mm")
        case .dateOnly(let day):
            return "\(day.isoString)（仅日期）"
        case .undated:
            return "无日期"
        }
    }

    private static func format(
        date: Date,
        timeZoneId: String,
        utcOffsetSeconds: Int,
        pattern: String
    ) -> String {
        let key = "\(timeZoneId)|\(utcOffsetSeconds)|\(pattern)"
        let formatter: DateFormatter
        if let cached = formatterCache[key] {
            formatter = cached
        } else {
            let created = DateFormatter()
            created.calendar = gregorianCalendar
            created.locale = zhLocale
            created.timeZone = resolvedTimeZone(id: timeZoneId, utcOffsetSeconds: utcOffsetSeconds)
            created.dateFormat = pattern
            formatterCache[key] = created
            formatter = created
        }
        return formatter.string(from: date)
    }
}

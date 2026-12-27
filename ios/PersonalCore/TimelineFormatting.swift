import Foundation

/// Captured time zone identity plus the recorded UTC offset, carried together wherever an
/// occurrence is displayed or stored.
public struct EventTimeZone: Hashable, Sendable {
    public let identifier: String
    public let utcOffsetSeconds: Int

    public init(identifier: String, utcOffsetSeconds: Int) {
        self.identifier = identifier
        self.utcOffsetSeconds = utcOffsetSeconds
    }

    public init(timeZone: TimeZone, at date: Date) {
        self.identifier = timeZone.identifier
        self.utcOffsetSeconds = timeZone.secondsFromGMT(for: date)
    }

    /// Resolves the zone deterministically: identifier first, then the recorded offset, then GMT.
    /// Never falls back to the device's current zone, which would depend on wall-clock state.
    public var resolved: TimeZone {
        TimeZone(identifier: identifier) ?? TimeZone(secondsFromGMT: utcOffsetSeconds) ?? .gmt
    }

    public var offsetText: String {
        let sign = utcOffsetSeconds >= 0 ? "+" : "-"
        let absSeconds = abs(utcOffsetSeconds)
        return String(format: "UTC%@%02d:%02d", sign, absSeconds / 3600, (absSeconds % 3600) / 60)
    }

    public var displayText: String {
        "\(identifier) (\(offsetText))"
    }

    public func format(_ date: Date, pattern: String) -> String {
        TimelineDateFormatterCache.shared.string(from: date, timeZone: self, pattern: pattern)
    }
}

public enum EventOccurrenceTextStyle: Sendable {
    /// Full occurrence label, e.g. `2026-12-25 23:55`, `2026-12-20`, or `无日期`.
    case full
    /// Compact row label: time only for timed records, never a fabricated 00:00.
    case rowTime
    /// Editor/summary label, e.g. `2026-12-20（仅日期）`.
    case summary
}

private final class TimelineDateFormatterCache: @unchecked Sendable {
    static let shared = TimelineDateFormatterCache()

    private let lock = NSLock()
    private var formatters: [String: DateFormatter] = [:]

    func string(from date: Date, timeZone: EventTimeZone, pattern: String) -> String {
        let key = "\(timeZone.identifier)|\(timeZone.utcOffsetSeconds)|\(pattern)"
        lock.lock()
        defer { lock.unlock() }
        if let cached = formatters[key] {
            return cached.string(from: date)
        }
        let created = DateFormatter()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone.resolved
        created.calendar = calendar
        created.locale = Locale(identifier: "zh_Hans_CN")
        created.timeZone = timeZone.resolved
        created.dateFormat = pattern
        formatters[key] = created
        return created.string(from: date)
    }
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

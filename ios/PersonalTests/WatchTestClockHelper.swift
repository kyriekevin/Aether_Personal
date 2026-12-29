import Foundation
import XCTest
import PersonalCore

final class WatchTestClock: TimelineClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    private var tz: TimeZone

    init(date: Date, timeZone: TimeZone) {
        self.current = date
        self.tz = timeZone
    }

    func now() -> Date { lock.withLock { current } }
    func currentTimeZone() -> TimeZone { lock.withLock { tz } }

    func set(date: Date, timeZone: TimeZone? = nil) {
        lock.withLock {
            current = date
            if let timeZone { tz = timeZone }
        }
    }
}

func makeWatchTestDate(
    _ year: Int,
    _ month: Int,
    _ day: Int,
    _ hour: Int,
    _ minute: Int,
    timeZone: TimeZone
) throws -> Date {
    var comps = DateComponents()
    comps.calendar = Calendar(identifier: .gregorian)
    comps.timeZone = timeZone
    comps.year = year
    comps.month = month
    comps.day = day
    comps.hour = hour
    comps.minute = minute
    return try XCTUnwrap(comps.date)
}

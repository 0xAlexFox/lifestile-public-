import XCTest
@testable import Lifestyle

final class NutritionActiveEnergyTests: XCTestCase {
    func testTodayStopsAtObservationTimeAndFutureHasNoWindow() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-06T21:15:00Z"))
        let window = try XCTUnwrap(NutritionActiveEnergyWindow(day: "2026-12-07", zone: "Europe/Moscow", now: now))
        XCTAssertEqual(window.end, now)
        XCTAssertEqual(window.end.timeIntervalSince(window.day.start), 15 * 60)
        XCTAssertTrue(window.isPartial)
        XCTAssertNil(NutritionActiveEnergyWindow(day: "2026-12-08", zone: "Europe/Moscow", now: now))
        XCTAssertNil(NutritionActiveEnergyWindow(day: "2026-02-31", zone: "Europe/Moscow", now: now))
    }

    func testCompletedDayUsesCalendarBoundsAcrossClockChanges() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-06T12:00:00Z"))
        let spring = try XCTUnwrap(NutritionActiveEnergyWindow(day: "2026-03-29", zone: "Europe/Berlin", now: now))
        let autumn = try XCTUnwrap(NutritionActiveEnergyWindow(day: "2026-10-25", zone: "Europe/Berlin", now: now))
        XCTAssertEqual(spring.day.duration, 23 * 3600)
        XCTAssertEqual(autumn.day.duration, 25 * 3600)
        XCTAssertEqual(autumn.end, autumn.day.end)
        XCTAssertFalse(autumn.isPartial)
    }

    func testKnownZeroIsDistinctFromMissingOrInvalidEnergy() {
        XCTAssertEqual(NutritionActiveEnergyWindow.kilocalories(0), 0)
        XCTAssertEqual(NutritionActiveEnergyWindow.kilocalories(42.5), 42.5)
        XCTAssertNil(NutritionActiveEnergyWindow.kilocalories(nil))
        XCTAssertNil(NutritionActiveEnergyWindow.kilocalories(-1))
        XCTAssertNil(NutritionActiveEnergyWindow.kilocalories(.infinity))
    }

    func testReadLimitClampsDayAndCanMakeItUnavailable() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-06T12:00:00Z"))
        var window = try XCTUnwrap(NutritionActiveEnergyWindow(day: "2026-12-06", zone: "Europe/Moscow", now: now))
        let cutoff = window.day.start.addingTimeInterval(3600)
        window.limitHistory(from: cutoff)
        XCTAssertEqual(window.start, cutoff)
        XCTAssertTrue(window.hasLimitedHistory)
        XCTAssertTrue(window.isReadable)
        window.limitHistory(from: now)
        XCTAssertFalse(window.isReadable)
    }
}

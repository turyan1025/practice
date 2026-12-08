import XCTest
@testable import TrainAlarm

/// Checks the "when should the alarm ring?" rules. Run with ⌘U in Xcode.
final class WakeDeciderTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func input(
        alarmIn seconds: TimeInterval,
        mode: WakeMode = .minutesBefore,
        leadMinutes: Double = 5,
        previousStopDistance: Double? = nil,
        gps: GPSFix? = nil,
        isTest: Bool = false
    ) -> WakeInput {
        WakeInput(
            now: now,
            isTest: isTest,
            mode: mode,
            leadSeconds: leadMinutes * 60,
            scheduledAlarm: now.addingTimeInterval(seconds),
            previousStopDistanceToDestination: previousStopDistance,
            gps: gps
        )
    }

    private func fix(
        km: Double,
        fromOriginKm: Double? = 50,
        speed: Double = 60,
        accuracy: Double = 50,
        age: TimeInterval = 5
    ) -> GPSFix {
        GPSFix(
            distanceToDestination: km * 1000,
            distanceFromOrigin: fromOriginKm.map { $0 * 1000 },
            speed: speed,
            horizontalAccuracy: accuracy,
            age: age
        )
    }

    // MARK: Test alarm

    func testTestAlarmCountsDownThenRings() {
        XCTAssertEqual(WakeDecider.decide(input(alarmIn: 10, isTest: true)), .wait(.testCountdown(seconds: 10)))
        XCTAssertEqual(WakeDecider.decide(input(alarmIn: 0, isTest: true)), .ring(.test))
    }

    // MARK: Timetable only (no GPS)

    func testWaitsBeforeScheduledTimeWithoutGPS() {
        XCTAssertEqual(WakeDecider.decide(input(alarmIn: 600)), .wait(.onSchedule))
    }

    func testRingsAtScheduledTimeWithoutGPS() {
        XCTAssertEqual(WakeDecider.decide(input(alarmIn: 0)), .ring(.timetable))
        XCTAssertEqual(WakeDecider.decide(input(alarmIn: -30)), .ring(.timetable))
    }

    // MARK: GPS rings early

    func testGPSRingsEarlyWhenWithinLeadTime() {
        // 15 km at 60 m/s ≈ 250 s, under the 5-minute lead time.
        let decision = WakeDecider.decide(input(alarmIn: 900, gps: fix(km: 15)))
        guard case .ring(.gpsClose) = decision else { return XCTFail("Expected GPS ring, got \(decision)") }
    }

    func testGPSRingsWhenVeryClose() {
        let decision = WakeDecider.decide(input(alarmIn: 900, gps: fix(km: 2, speed: 0)))
        guard case .ring(.gpsClose) = decision else { return XCTFail("Expected GPS ring, got \(decision)") }
    }

    func testSlowOrStoppedTrainUsesMinimumSpeed() {
        // Stopped 30 km away: assumed 25 m/s → 1200 s, more than 5 min, so no ring yet.
        XCTAssertEqual(WakeDecider.decide(input(alarmIn: 900, gps: fix(km: 30, speed: 0))), .wait(.onSchedule))
    }

    // MARK: Late trains

    func testWaitsForGPSWhenTrainIsLate() {
        // Timetable says ring now, but GPS shows 60 km to go at 60 m/s (1000 s, well past 5 + 3 min).
        let decision = WakeDecider.decide(input(alarmIn: 0, gps: fix(km: 60)))
        guard case .wait(.trainLate) = decision else { return XCTFail("Expected late wait, got \(decision)") }
    }

    func testSlightlyBehindStillRingsOnTimetable() {
        // 25 km at 60 m/s ≈ 417 s: later than 5 min but within the 3-minute margin.
        XCTAssertEqual(WakeDecider.decide(input(alarmIn: 0, gps: fix(km: 25))), .ring(.timetable))
    }

    // MARK: Bad GPS is ignored

    func testStaleGPSIsIgnored() {
        XCTAssertEqual(WakeDecider.decide(input(alarmIn: 0, gps: fix(km: 60, age: 600))), .ring(.timetable))
        XCTAssertEqual(WakeDecider.decide(input(alarmIn: 900, gps: fix(km: 2, age: 600))), .wait(.onSchedule))
    }

    func testInaccurateGPSIsIgnored() {
        XCTAssertEqual(WakeDecider.decide(input(alarmIn: 0, gps: fix(km: 60, accuracy: 3_000))), .ring(.timetable))
        XCTAssertEqual(WakeDecider.decide(input(alarmIn: 0, gps: fix(km: 60, accuracy: -1))), .ring(.timetable))
    }

    // MARK: Short trips

    func testNoGPSRingWhileStillAtBoardingStation() {
        // Taipei → Banqiao style: destination 7 km away, but we haven't left the platform.
        XCTAssertEqual(
            WakeDecider.decide(input(alarmIn: 120, gps: fix(km: 7, fromOriginKm: 0.2, speed: 0))),
            .wait(.onSchedule)
        )
    }

    // MARK: One stop before

    func testOneStopRingsAfterPassingPreviousStop() {
        // Previous stop is 40 km from yours; we're now 38 km away and moving.
        let decision = WakeDecider.decide(input(alarmIn: 300, mode: .oneStopBefore, previousStopDistance: 40_000, gps: fix(km: 38)))
        XCTAssertEqual(decision, .ring(.passedPreviousStop))
    }

    func testOneStopWaitsWhenNotYetAtPreviousStop() {
        // Timetable time has come, but we're still 50 km out (previous stop is at 40 km).
        let decision = WakeDecider.decide(input(alarmIn: 0, mode: .oneStopBefore, previousStopDistance: 40_000, gps: fix(km: 50)))
        guard case .wait(.trainLate) = decision else { return XCTFail("Expected late wait, got \(decision)") }
    }

    func testOneStopRingsOnTimetableWhileAtPreviousStop() {
        // Stopped at the previous station (40 km) when the timetable says it departs.
        let decision = WakeDecider.decide(input(alarmIn: 0, mode: .oneStopBefore, previousStopDistance: 40_000, gps: fix(km: 40, speed: 0)))
        XCTAssertEqual(decision, .ring(.timetable))
    }
}

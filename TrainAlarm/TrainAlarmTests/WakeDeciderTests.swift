import XCTest
@testable import TrainAlarm

/// Checks the "when should the alarm ring?" rules. Run with ⌘U in Xcode.
final class WakeDeciderTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func input(
        alarmIn seconds: TimeInterval,
        mode: WakeMode = .minutesBefore,
        previousStopDistance: Double? = nil,
        gps: GPSFix? = nil,
        delayMinutes: Double? = nil,
        isTest: Bool = false
    ) -> WakeInput {
        WakeInput(
            now: now,
            isTest: isTest,
            mode: mode,
            scheduledAlarm: now.addingTimeInterval(seconds),
            previousStopDistanceToDestination: previousStopDistance,
            gps: gps,
            delay: delayMinutes.map { $0 * 60 }
        )
    }

    private func fix(km: Double, fromOriginKm: Double? = 50, accuracy: Double = 50, age: TimeInterval = 5) -> GPSFix {
        GPSFix(
            distanceToDestination: km * 1000,
            distanceFromOrigin: fromOriginKm.map { $0 * 1000 },
            horizontalAccuracy: accuracy,
            age: age
        )
    }

    // MARK: Test alarm

    func testTestAlarmCountsDownThenRings() {
        XCTAssertEqual(WakeDecider.decide(input(alarmIn: 10, isTest: true)), .wait(.testCountdown(seconds: 10)))
        XCTAssertEqual(WakeDecider.decide(input(alarmIn: 0, isTest: true)), .ring(.test))
    }

    // MARK: Timetable

    func testWaitsBeforeScheduledTime() {
        XCTAssertEqual(WakeDecider.decide(input(alarmIn: 600)), .wait(.onSchedule))
    }

    func testRingsAtScheduledTime() {
        XCTAssertEqual(WakeDecider.decide(input(alarmIn: 0)), .ring(.timetable(delay: 0)))
        XCTAssertEqual(WakeDecider.decide(input(alarmIn: -30)), .ring(.timetable(delay: 0)))
    }

    func testBeingFarAwayNoLongerRingsEarly() {
        // The old distance ÷ speed rule would have rung here (15 km at speed). Now only the timetable decides.
        XCTAssertEqual(WakeDecider.decide(input(alarmIn: 900, gps: fix(km: 15))), .wait(.onSchedule))
    }

    // MARK: Late trains

    func testLateTrainMovesAlarmLater() {
        // 5 min late: the alarm moves 4 min later (5 minus the 1-minute safety margin).
        XCTAssertEqual(WakeDecider.decide(input(alarmIn: 0, delayMinutes: 5)), .wait(.trainLate(delay: 300)))
        XCTAssertEqual(WakeDecider.decide(input(alarmIn: -230, delayMinutes: 5)), .wait(.trainLate(delay: 300)))
        XCTAssertEqual(WakeDecider.decide(input(alarmIn: -240, delayMinutes: 5)), .ring(.timetable(delay: 300)))
    }

    func testSmallDelayCountsAsOnTime() {
        XCTAssertEqual(WakeDecider.decide(input(alarmIn: 0, delayMinutes: 1.5)), .ring(.timetable(delay: 0)))
    }

    func testEarlyTrainNeverDelaysOrHurriesTheAlarm() {
        XCTAssertEqual(WakeDecider.decide(input(alarmIn: 0, delayMinutes: -3)), .ring(.timetable(delay: 0)))
        XCTAssertEqual(WakeDecider.decide(input(alarmIn: 60, delayMinutes: -3)), .wait(.onSchedule))
    }

    func testAlarmShiftIsCapped() {
        XCTAssertEqual(WakeDecider.alarmShift(for: 3 * 60 * 60), WakeDecider.maxShift)
        XCTAssertEqual(WakeDecider.alarmShift(for: nil), 0)
    }

    func testCloseToStopRingsEvenIfThoughtLate() {
        let decision = WakeDecider.decide(input(alarmIn: 0, gps: fix(km: 2), delayMinutes: 10))
        XCTAssertEqual(decision, .ring(.closeToStop))
    }

    // MARK: Safety net: very close

    func testRingsWhenVeryCloseToStop() {
        XCTAssertEqual(WakeDecider.decide(input(alarmIn: 900, gps: fix(km: 2))), .ring(.closeToStop))
    }

    func testStaleOrInaccurateGPSIsIgnored() {
        XCTAssertEqual(WakeDecider.decide(input(alarmIn: 900, gps: fix(km: 2, age: 600))), .wait(.onSchedule))
        XCTAssertEqual(WakeDecider.decide(input(alarmIn: 900, gps: fix(km: 2, accuracy: 3_000))), .wait(.onSchedule))
        XCTAssertEqual(WakeDecider.decide(input(alarmIn: 900, gps: fix(km: 2, accuracy: -1))), .wait(.onSchedule))
    }

    func testNoGPSRingWhileStillAtBoardingStation() {
        // Taipei → Banqiao style: destination 2 km away, but we haven't left the platform.
        XCTAssertEqual(WakeDecider.decide(input(alarmIn: 120, gps: fix(km: 2, fromOriginKm: 0.2))), .wait(.onSchedule))
    }

    // MARK: One stop before

    func testOneStopRingsAfterPassingPreviousStop() {
        // Previous stop is 40 km from yours; we're now 38 km away.
        let decision = WakeDecider.decide(input(alarmIn: 300, mode: .oneStopBefore, previousStopDistance: 40_000, gps: fix(km: 38)))
        XCTAssertEqual(decision, .ring(.passedPreviousStop))
    }

    func testOneStopWaitsForLateTrain() {
        let decision = WakeDecider.decide(input(alarmIn: 0, mode: .oneStopBefore, previousStopDistance: 40_000,
                                                gps: fix(km: 50), delayMinutes: 6))
        XCTAssertEqual(decision, .wait(.trainLate(delay: 360)))
    }

    func testOneStopRingsOnTimetableWhileAtPreviousStop() {
        let decision = WakeDecider.decide(input(alarmIn: 0, mode: .oneStopBefore, previousStopDistance: 40_000, gps: fix(km: 40)))
        XCTAssertEqual(decision, .ring(.timetable(delay: 0)))
    }
}

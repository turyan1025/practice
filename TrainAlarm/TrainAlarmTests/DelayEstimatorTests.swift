import CoreLocation
import XCTest
@testable import TrainAlarm

/// Checks how late the train is, worked out from GPS and the timetable.
final class DelayEstimatorTests: XCTestCase {
    private let taipei = CLLocationCoordinate2D(latitude: 25.0479, longitude: 121.5171)
    private let banqiao = CLLocationCoordinate2D(latitude: 25.0143, longitude: 121.4634)
    private let taichung = CLLocationCoordinate2D(latitude: 24.1121, longitude: 120.6162)

    private func time(_ hhmm: String) -> Date {
        TaipeiTime.date(day: "2026-12-14", time: hhmm)!
    }

    private func stop(_ name: String, _ at: CLLocationCoordinate2D, arrival: String?, departure: String?) -> TrainStop {
        TrainStop(stationID: name, nameZh: name, nameEn: "",
                  arrival: arrival.map(time), departure: departure.map(time),
                  latitude: at.latitude, longitude: at.longitude)
    }

    /// Taipei 08:00 → Banqiao 08:07/08:09 → Taichung 08:50.
    private var stops: [TrainStop] {
        [stop("台北", taipei, arrival: nil, departure: "08:00"),
         stop("板橋", banqiao, arrival: "08:07", departure: "08:09"),
         stop("台中", taichung, arrival: "08:50", departure: nil)]
    }

    private var halfwayToTaichung: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: (banqiao.latitude + taichung.latitude) / 2,
                               longitude: (banqiao.longitude + taichung.longitude) / 2)
    }

    func testOnTimeBetweenStations() throws {
        // Halfway through the 08:09 → 08:50 run is about 08:29:30.
        let delay = try XCTUnwrap(DelayEstimator.delay(at: halfwayToTaichung, now: time("08:29").addingTimeInterval(30), stops: stops))
        XCTAssertEqual(delay, 0, accuracy: 60)
    }

    func testLateBetweenStations() throws {
        let delay = try XCTUnwrap(DelayEstimator.delay(at: halfwayToTaichung, now: time("08:35").addingTimeInterval(30), stops: stops))
        XCTAssertEqual(delay, 360, accuracy: 60)
    }

    func testWaitingAtAStationIsOnTime() {
        XCTAssertEqual(DelayEstimator.delay(at: banqiao, now: time("08:08"), stops: stops), 0)
    }

    func testStillAtAStationAfterDepartureIsLate() {
        XCTAssertEqual(DelayEstimator.delay(at: banqiao, now: time("08:12"), stops: stops), 180)
    }

    func testBoardingEarlyIsOnTime() {
        XCTAssertEqual(DelayEstimator.delay(at: taipei, now: time("07:45"), stops: stops), 0)
    }

    func testOffTheRouteGivesNothing() {
        let tainan = CLLocationCoordinate2D(latitude: 22.9256, longitude: 120.2863)
        XCTAssertNil(DelayEstimator.delay(at: tainan, now: time("08:30"), stops: stops))
    }

    func testNextStopFollowsTheDelay() {
        XCTAssertEqual(DelayEstimator.nextStop(in: stops, now: time("08:05"), delay: 0)?.nameZh, "板橋")
        XCTAssertEqual(DelayEstimator.nextStop(in: stops, now: time("08:10"), delay: 0)?.nameZh, "台中")
        XCTAssertEqual(DelayEstimator.nextStop(in: stops, now: time("08:10"), delay: 300)?.nameZh, "板橋")
    }

    // MARK: Smoothing

    func testTrackerUsesTheMiddleReading() {
        var tracker = DelayTracker()
        let start = time("08:20")
        tracker.add(240, at: start)
        tracker.add(900, at: start.addingTimeInterval(60))   // one odd reading
        tracker.add(300, at: start.addingTimeInterval(120))
        XCTAssertEqual(tracker.current(now: start.addingTimeInterval(130)), 300)
    }

    func testTrackerPicksTheEarlierOfTwo() {
        var tracker = DelayTracker()
        let start = time("08:20")
        tracker.add(600, at: start)
        tracker.add(240, at: start.addingTimeInterval(60))
        XCTAssertEqual(tracker.current(now: start.addingTimeInterval(70)), 240)
    }

    func testTrackerIgnoresReadingsTooCloseTogether() {
        var tracker = DelayTracker()
        let start = time("08:20")
        tracker.add(240, at: start)
        tracker.add(900, at: start.addingTimeInterval(5))
        XCTAssertEqual(tracker.readings.count, 1)
    }

    func testTrackerForgetsAfterLongSilence() {
        var tracker = DelayTracker()
        let start = time("08:20")
        tracker.add(300, at: start)
        XCTAssertNil(tracker.current(now: start.addingTimeInterval(DelayTracker.trustFor + 1)))
    }
}

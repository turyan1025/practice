import CoreLocation
import XCTest
@testable import TrainAlarm

final class OnboardFinderTests: XCTestCase {
    private let taipei = (id: "1000", name: "台北", lat: 25.0479, lon: 121.5171)
    private let banqiao = (id: "1010", name: "板橋", lat: 25.0143, lon: 121.4634)
    private let taichung = (id: "1040", name: "台中", lat: 24.1121, lon: 120.6162)

    private func time(_ hhmm: String) -> Date {
        TaipeiTime.date(day: "2026-12-14", time: hhmm)!
    }

    private func stop(_ station: (id: String, name: String, lat: Double, lon: Double),
                      arrival: String?, departure: String?) -> TrainStop {
        TrainStop(stationID: station.id, nameZh: station.name, nameEn: "",
                  arrival: arrival.map(time), departure: departure.map(time),
                  latitude: station.lat, longitude: station.lon)
    }

    /// Southbound: Taipei 08:00 → Banqiao 08:07/08:09 → Taichung 08:50.
    private var southbound: [TrainStop] {
        [stop(taipei, arrival: nil, departure: "08:00"),
         stop(banqiao, arrival: "08:07", departure: "08:09"),
         stop(taichung, arrival: "08:50", departure: nil)]
    }

    /// Northbound: Taichung 08:00 → Banqiao 08:41/08:43 → Taipei 08:50.
    private var northbound: [TrainStop] {
        [stop(taichung, arrival: nil, departure: "08:00"),
         stop(banqiao, arrival: "08:41", departure: "08:43"),
         stop(taipei, arrival: "08:50", departure: nil)]
    }

    private func midpoint(_ a: (id: String, name: String, lat: Double, lon: Double),
                          _ b: (id: String, name: String, lat: Double, lon: Double),
                          course: Double = -1, speed: Double = -1) -> CLLocation {
        CLLocation(coordinate: CLLocationCoordinate2D(latitude: (a.lat + b.lat) / 2, longitude: (a.lon + b.lon) / 2),
                   altitude: 0, horizontalAccuracy: 50, verticalAccuracy: -1,
                   course: course, speed: speed, timestamp: Date())
    }

    func testNotRunningBeforeBoarding() {
        XCTAssertNil(OnboardFinder.expectedPosition(of: southbound, at: time("07:50")))
    }

    func testWaitingAtFirstStation() throws {
        let position = try XCTUnwrap(OnboardFinder.expectedPosition(of: southbound, at: time("07:57")))
        XCTAssertEqual(position.nextIndex, 1)
        XCTAssertEqual(position.location.coordinate.latitude, taipei.lat, accuracy: 0.0001)
    }

    func testStoppedAtIntermediateStation() throws {
        let position = try XCTUnwrap(OnboardFinder.expectedPosition(of: southbound, at: time("08:08")))
        XCTAssertEqual(position.nextIndex, 2)
        XCTAssertEqual(position.location.coordinate.latitude, banqiao.lat, accuracy: 0.0001)
    }

    func testHalfwayBetweenStations() throws {
        let halfway = time("08:29").addingTimeInterval(30)
        let position = try XCTUnwrap(OnboardFinder.expectedPosition(of: southbound, at: halfway))
        XCTAssertEqual(position.nextIndex, 2)
        XCTAssertLessThan(position.location.distance(from: midpoint(banqiao, taichung)), 1_000)
    }

    func testNotRunningAfterLastStop() {
        XCTAssertNil(OnboardFinder.expectedPosition(of: southbound, at: time("08:55")))
    }

    func testFindsTheTrainYouAreOn() throws {
        let here = midpoint(banqiao, taichung)
        let found = OnboardFinder.candidates(
            trains: [("0101", southbound), ("0102", northbound)],
            at: time("08:29").addingTimeInterval(30), here: here)
        let best = try XCTUnwrap(found.first)
        XCTAssertEqual(best.trainNo, "0101")
        XCTAssertEqual(best.nextStop.nameZh, "台中")
        XCTAssertEqual(best.lastStop.nameZh, "板橋")
        XCTAssertEqual(Array(best.remainingIndexes), [2])
    }

    func testDirectionRulesOutOncomingTrain() {
        // Moving south-west at 80 m/s: the northbound train is going the other way.
        let here = midpoint(banqiao, taichung, course: 220, speed: 80)
        let found = OnboardFinder.candidates(
            trains: [("0101", southbound), ("0102", northbound)],
            at: time("08:29").addingTimeInterval(30), here: here)
        XCTAssertEqual(found.map(\.trainNo), ["0101"])
    }

    func testLateTrainIsStillFound() {
        // Where the train should have been at 08:29:30, but it's now 08:35.
        let here = midpoint(banqiao, taichung)
        let found = OnboardFinder.candidates(trains: [("0101", southbound)], at: time("08:35"), here: here)
        XCTAssertEqual(found.first?.trainNo, "0101")
    }

    func testNothingFoundFarFromAnyTrain() {
        let tainan = CLLocation(latitude: 22.9256, longitude: 120.2863)
        let found = OnboardFinder.candidates(trains: [("0101", southbound)], at: time("08:30"), here: tainan)
        XCTAssertTrue(found.isEmpty)
    }

    func testBearingTaipeiToTaichungIsSouthWest() {
        let degrees = OnboardFinder.bearing(
            from: CLLocationCoordinate2D(latitude: taipei.lat, longitude: taipei.lon),
            to: CLLocationCoordinate2D(latitude: taichung.lat, longitude: taichung.lon))
        XCTAssertTrue((200...240).contains(degrees), "\(degrees)")
    }
}

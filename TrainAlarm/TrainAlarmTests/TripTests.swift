import XCTest
@testable import TrainAlarm

/// Checks the "next stop" and "stops left" shown on the trip screen.
final class TripTests: XCTestCase {
    private func time(_ hhmm: String) -> Date {
        TaipeiTime.date(day: "2026-12-14", time: hhmm)!
    }

    private func stop(_ name: String, arrival: String?, departure: String?) -> TrainStop {
        TrainStop(stationID: name, nameZh: name, nameEn: "",
                  arrival: arrival.map(time), departure: departure.map(time),
                  latitude: nil, longitude: nil)
    }

    /// Taipei 08:00 → Banqiao 08:07/08:09 → Taoyuan 08:20/08:21 → Taichung 08:50.
    private var trip: Trip {
        let taipei = Station(id: "1000", nameZh: "台北", nameEn: "Taipei", latitude: nil, longitude: nil)
        let taichung = Station(id: "1040", nameZh: "台中", nameEn: "Taichung", latitude: nil, longitude: nil)
        return Trip(
            trainNo: "0803", origin: taipei, destination: taichung,
            departure: time("08:00"), arrival: time("08:50"),
            leadMinutes: 5, isTest: false, wakeMode: .minutesBefore,
            stops: [stop("台北", arrival: nil, departure: "08:00"),
                    stop("板橋", arrival: "08:07", departure: "08:09"),
                    stop("桃園", arrival: "08:20", departure: "08:21"),
                    stop("台中", arrival: "08:50", departure: nil)]
        )
    }

    func testNextStop() {
        XCTAssertEqual(trip.nextStop(now: time("07:58"))?.nameZh, "板橋")
        XCTAssertEqual(trip.nextStop(now: time("08:10"))?.nameZh, "桃園")
        XCTAssertEqual(trip.nextStop(now: time("08:30"))?.nameZh, "台中")
        XCTAssertNil(trip.nextStop(now: time("08:55")))
    }

    func testStopsLeft() {
        XCTAssertEqual(trip.stopsLeft(now: time("08:01")), 3)
        XCTAssertEqual(trip.stopsLeft(now: time("08:10")), 2)
        XCTAssertEqual(trip.stopsLeft(now: time("08:30")), 1)
        XCTAssertEqual(trip.stopsLeft(now: time("08:55")), 0)
    }
}

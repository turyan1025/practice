import XCTest
@testable import TrainAlarm

final class OfflineTimetableTests: XCTestCase {
    private let json = """
    {
      "downloaded": "2026-12-08",
      "stations": [
        {"id": "0990", "nameZh": "南港", "nameEn": "Nangang", "lat": 25.05, "lon": 121.61},
        {"id": "1000", "nameZh": "台北", "nameEn": "Taipei", "lat": 25.04, "lon": 121.51},
        {"id": "1040", "nameZh": "台中", "nameEn": "Taichung", "lat": 24.11, "lon": 120.61},
        {"id": "1070", "nameZh": "左營", "nameEn": "Zuoying", "lat": 22.68, "lon": 120.30}
      ],
      "trains": [
        {"no": "0101", "days": "1111111", "stops": [
          {"s": "0990", "d": "06:00"}, {"s": "1000", "a": "06:10", "d": "06:12"}, {"s": "1070", "a": "07:40"}]},
        {"no": "0103", "days": "0000011", "stops": [
          {"s": "0990", "d": "07:00"}, {"s": "1070", "a": "08:40"}]},
        {"no": "0105", "days": "1111111", "stops": [
          {"s": "1000", "d": "23:30"}, {"s": "1040", "a": "23:50", "d": "23:52"}, {"s": "1070", "a": "00:30"}]},
        {"no": "0107", "days": "1111111", "from": "2026-01-01", "until": "2026-12-31", "stops": [
          {"s": "0990", "d": "09:00"}, {"s": "1070", "a": "10:40"}]},
        {"no": "0107", "days": "1111111", "from": "2027-01-01", "stops": [
          {"s": "0990", "d": "09:05"}, {"s": "1070", "a": "10:45"}]},
        {"no": "0102", "days": "1111111", "stops": [
          {"s": "1070", "d": "06:00"}, {"s": "0990", "a": "07:40"}]}
      ]
    }
    """

    private func timetable(_ text: String? = nil) throws -> OfflineTimetable {
        try JSONDecoder().decode(OfflineTimetable.self, from: Data((text ?? json).utf8))
    }

    private func day(_ value: String, _ time: String = "05:00") -> Date {
        TaipeiTime.date(day: value, time: time)!
    }

    func testWeekdayIndexStartsOnMonday() {
        XCTAssertEqual(TaipeiTime.weekdayIndex(day("2026-12-07")), 0) // Monday
        XCTAssertEqual(TaipeiTime.weekdayIndex(day("2026-12-12")), 5) // Saturday
    }

    func testStationsKeepFileOrder() throws {
        XCTAssertEqual(try timetable().stationList.map(\.id), ["0990", "1000", "1040", "1070"])
    }

    func testWeekdayTrainsOnly() throws {
        let trains = try timetable().trains(from: "0990", to: "1070", on: day("2026-12-07"))
        XCTAssertEqual(trains.map(\.trainNo), ["0101", "0107"])
    }

    func testWeekendTrainAppearsOnSaturday() throws {
        let trains = try timetable().trains(from: "0990", to: "1070", on: day("2026-12-12"))
        XCTAssertEqual(trains.map(\.trainNo), ["0101", "0103", "0107"])
    }

    func testDirectionMatters() throws {
        let northbound = try timetable().trains(from: "1070", to: "0990", on: day("2026-12-07"))
        XCTAssertEqual(northbound.map(\.trainNo), ["0102"])
    }

    func testTimesAndEndingStation() throws {
        let train = try XCTUnwrap(try timetable().trains(from: "1000", to: "1070", on: day("2026-12-07")).first)
        XCTAssertEqual(train.trainNo, "0101")
        XCTAssertEqual(TaipeiTime.string(train.departure), "06:12")
        XCTAssertEqual(TaipeiTime.string(train.arrival), "07:40")
        XCTAssertEqual(train.endingStationName, "左營")
    }

    func testTrainPastMidnightArrivesNextDay() throws {
        let trains = try timetable().trains(from: "1000", to: "1070", on: day("2026-12-07"))
        let late = try XCTUnwrap(trains.first { $0.trainNo == "0105" })
        XCTAssertEqual(late.arrival.timeIntervalSince(late.departure), 60 * 60, accuracy: 1)
    }

    func testNewerVersionOfTrainWins() throws {
        let trains = try timetable().trains(from: "0990", to: "1070", on: day("2027-01-04"))
        let train = try XCTUnwrap(trains.first { $0.trainNo == "0107" })
        XCTAssertEqual(TaipeiTime.string(train.departure), "09:05")
    }

    func testStaleAfterSixMonths() throws {
        let table = try timetable()
        XCTAssertFalse(table.isStale(now: day("2027-03-01")))
        XCTAssertTrue(table.isStale(now: day("2027-07-01")))
    }

    func testStopsForTrain() throws {
        let table = try timetable()
        let stops = table.stops(trainNo: "0101", on: day("2026-12-07"), stations: table.stationList)
        XCTAssertEqual(stops.map(\.stationID), ["0990", "1000", "1070"])
        XCTAssertEqual(stops[1].nameZh, "台北")
        XCTAssertNotNil(stops[1].location)
        XCTAssertEqual(stops[1].arrival.map(TaipeiTime.string), "06:10")
        XCTAssertEqual(stops[1].departure.map(TaipeiTime.string), "06:12")
    }

    func testNoStopsWhenTrainDoesNotRunThatDay() throws {
        XCTAssertTrue(try timetable().stops(trainNo: "0103", on: day("2026-12-07"), stations: []).isEmpty)
    }

    func testOutOfDateTimetableStillShowsTrains() throws {
        let old = """
        {"downloaded": "2025-01-01", "stations": [], "trains": [
          {"no": "0201", "days": "1111111", "from": "2025-01-01", "until": "2025-06-30", "stops": [
            {"s": "0990", "d": "08:00"}, {"s": "1070", "a": "09:40"}]}]}
        """
        let table = try timetable(old)
        XCTAssertFalse(table.covers(day("2026-12-07")))
        XCTAssertTrue(table.isStale(now: day("2026-12-07")))
        XCTAssertEqual(table.trains(from: "0990", to: "1070", on: day("2026-12-07")).map(\.trainNo), ["0201"])
    }
}

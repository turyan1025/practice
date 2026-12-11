import Foundation

/// The THSR timetable that ships inside the app (THSRTimetable.json), so it works
/// with no TDX key and no internet. Regenerate it with tools/update_thsr_timetable.py.
///
/// It's THSR's regular timetable: extra holiday trains and same-day changes are
/// only available live from TDX, which the app uses instead whenever a key is set.
struct OfflineTimetable: Decodable {
    struct StationRow: Decodable {
        let id: String
        let nameZh: String
        let nameEn: String
        let lat: Double?
        let lon: Double?
    }

    struct StopRow: Decodable {
        let s: String   // station ID
        let a: String?  // arrival "HH:mm"
        let d: String?  // departure "HH:mm"
    }

    struct TrainRow: Decodable {
        let no: String
        /// Which weekdays it runs, Monday first: "1111100" = weekdays only.
        let days: String
        /// First and last day this version of the train applies ("yyyy-MM-dd"), if known.
        let from: String?
        let until: String?
        let stops: [StopRow]

        func runs(onWeekday index: Int) -> Bool {
            guard index >= 0, index < days.count else { return false }
            return days[days.index(days.startIndex, offsetBy: index)] == "1"
        }

        func isValid(on day: String) -> Bool {
            (from.map { $0 <= day } ?? true) && (until.map { day <= $0 } ?? true)
        }
    }

    let downloaded: String
    let stations: [StationRow]
    let trains: [TrainRow]

    /// The copy inside the app, or nil if the file is missing or damaged.
    static let bundled: OfflineTimetable? = {
        guard let url = Bundle.main.url(forResource: "THSRTimetable", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(OfflineTimetable.self, from: data)
    }()

    var stationList: [Station] {
        stations.map {
            Station(id: $0.id, nameZh: $0.nameZh, nameEn: $0.nameEn, latitude: $0.lat, longitude: $0.lon)
        }
    }

    /// False when every train's date range has ended, i.e. the built-in copy is out of date.
    func covers(_ date: Date) -> Bool {
        let day = TaipeiTime.dayString(date)
        return trains.contains { $0.isValid(on: day) }
    }

    /// True when THSR has probably changed its timetable since this copy was made:
    /// it's over 6 months old, or every train's date range has ended.
    func isStale(now: Date = Date()) -> Bool {
        if !covers(now) { return true }
        guard let made = TaipeiTime.date(day: downloaded, time: "00:00") else { return false }
        return now.timeIntervalSince(made) > 183 * 24 * 60 * 60
    }

    /// The trains running on `date` (Taiwan calendar). If the built-in copy is out of date,
    /// it falls back to the weekday pattern alone rather than showing nothing.
    func trainsRunning(on date: Date) -> [TrainRow] {
        let day = TaipeiTime.dayString(date)
        let weekday = TaipeiTime.weekdayIndex(date)
        let ignoreDates = !covers(date)

        var byNumber: [String: TrainRow] = [:]
        for train in trains where train.runs(onWeekday: weekday) && (ignoreDates || train.isValid(on: day)) {
            // If two versions of the same train both apply, the newer one wins.
            if let existing = byNumber[train.no], (existing.from ?? "") > (train.from ?? "") { continue }
            byNumber[train.no] = train
        }
        return Array(byNumber.values)
    }

    /// Trains from `originID` to `destinationID` on `date`, earliest first.
    func trains(from originID: String, to destinationID: String, on date: Date) -> [TrainOption] {
        let list = stationList
        return trainsRunning(on: date).compactMap { train in
            let stops = timeline(for: train, on: date, stations: list)
            guard let start = stops.firstIndex(where: { $0.stationID == originID }),
                  let end = stops.lastIndex(where: { $0.stationID == destinationID }),
                  start < end,
                  let departure = stops[start].departure ?? stops[start].arrival,
                  let arrival = stops[end].arrival ?? stops[end].departure
            else { return nil }
            return TrainOption(
                trainNo: train.no,
                departure: departure,
                arrival: arrival,
                endingStationName: stops.last?.nameZh ?? ""
            )
        }
        .sorted { $0.departure < $1.departure }
    }

    /// Every stop train `trainNo` makes on `date`, in order. Empty if it doesn't run that day.
    func stops(trainNo: String, on date: Date, stations: [Station]) -> [TrainStop] {
        guard let train = trainsRunning(on: date).first(where: { $0.no == trainNo }) else { return [] }
        return timeline(for: train, on: date, stations: stations.isEmpty ? stationList : stations)
    }

    /// Every train running on `date`, each with its stops and times.
    func allTrains(on date: Date, stations: [Station]) -> [(trainNo: String, stops: [TrainStop])] {
        let list = stations.isEmpty ? stationList : stations
        return trainsRunning(on: date).map { train in
            (trainNo: train.no, stops: timeline(for: train, on: date, stations: list))
        }
    }

    private func timeline(for train: TrainRow, on date: Date, stations: [Station]) -> [TrainStop] {
        let rows = train.stops.map {
            StopTimeline.Row(stationID: $0.s, nameZh: nil, nameEn: nil, arrival: $0.a, departure: $0.d)
        }
        return StopTimeline.build(day: TaipeiTime.dayString(date), rows: rows, stations: stations)
    }
}
